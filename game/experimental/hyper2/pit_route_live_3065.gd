extends RefCounted
## REV3C/D candidate: separate lane and garage routes in physical mm.
## Synthetic circuit-specific geometry, no historical survey or damage claims.
const P=preload("res://experimental/hyper2/pit_topology_3065.gd")
const D=preload("res://experimental/hyper2/dynamics_23.gd")
const KEY:="pit_network_3065"
const ACTOR:="pit_actor_3065"
const LIMIT:=22222 # 80 km/h nominal gameplay setting
const ACCEL:=4500
const BRAKE:=8000
const GAP:=7000
const GARAGE_SPEED:=6000
const SPUR_HALF:=8000
const STALL_OFFSET:=6500
const ENTRY_BUFFER:=35000
const ENTRY_BRAKE:=1800
const ENTRY_TARGET:=21500
const PLAN_BRAKE:=5500
const SUBSTEP_MS:=20
const RELEASE_REACTION_MS:=400
const ENTRY_QUEUE_PREVIEW:=350000
const MERGE_HOLD_MM:=12000

static func build(profile:Array,lap:int,code:String,roster:Array)->Dictionary:
	var data:Variant=JSON.parse_string(FileAccess.get_file_as_string("res://data/pit_layout_3065.json"))
	if not data is Dictionary or not data.layouts.has(code):return {}
	var spec:Dictionary=data.layouts[code]
	var n:int=profile.size();var e:int=int(spec.entry_index);var q:int=int(spec.exit_index)
	if e<=q or e>=n or q<0:return {}
	var raw:Array=[]
	var length:int=0
	for i in range(n):
		var a:=Vector2i(int(profile[i].x),int(profile[i].y))
		var b:=Vector2i(int(profile[(i+1)%n].x),int(profile[(i+1)%n].y))
		length+=int(Vector2(a-b).length())
		raw.append(a)
	if length<=0:return {}
	var main:Array=[]
	for a in raw:main.append(Vector2i(roundi(float(a.x)*lap/length),roundi(float(a.y)*lap/length)))
	main.append(main[0])
	var m:Dictionary=P.route(main)
	if m.is_empty():return {}
	var entry:int=int(profile[e].start_mm)
	var exit:int=lap+int(profile[q].start_mm)
	var span:int=exit-entry
	var points:Array=[main[e]]
	var previous:int=-1
	for j in range(e+1,n+q):
		var i:int=j%n
		var s:int=int(profile[i].start_mm)+(lap if j>=n else 0)-entry
		if s<45000 or span-s<45000 or (previous>=0 and s-previous<15000):continue
		var t:Vector2=Vector2(main[(i+1)%n]-main[(i+n-1)%n]).normalized()
		var offset:Vector2=Vector2(-t.y,t.x)*float(int(spec.side)*int(spec.offset_mm))
		var v:Vector2=Vector2(main[i])+offset
		points.append(Vector2i(roundi(v.x),roundi(v.y)));previous=s
	points.append(main[q])
	var pit:Dictionary=P.route(points)
	if pit.is_empty():return {}
	var teams:Array[String]=[]
	for car in roster:
		if not str(car.team) in teams:teams.append(str(car.team))
	teams.sort()
	var slots:Dictionary={}
	var first:int=int(pit.stations[1])+30000
	var last:int=int(pit.stations[-2])-30000
	if last-first<24000*maxi(1,teams.size()-1):return {}
	for i in range(teams.size()):slots[teams[i]]=first+(last-first)*i/maxi(1,teams.size()-1)
	var net:Dictionary=P.topology(main,points,int(m.stations[e]),int(m.length_mm)+int(m.stations[q]),slots)
	if net.is_empty():return {}
	net["track_entry_mm"]=entry;net["track_exit_mm"]=exit
	net["entry_units"]=int((entry*1000000+lap-1)/lap)
	net["lap_mm"]=lap;net["profile_scale_milli"]=float(length)*1000.0/lap
	net["spurs"]={}
	for team in teams:
		var station:int=int(slots[team])
		var a:Vector2=P.point_at(pit,station-SPUR_HALF);var b:Vector2=P.point_at(pit,station+SPUR_HALF)
		var t:Vector2=(b-a).normalized()
		var center:Vector2=P.point_at(pit,station)+Vector2(-t.y,t.x)*float(int(spec.side)*STALL_OFFSET)
		var spur:Dictionary=P.route([Vector2i(a.round()),Vector2i(center.round()),Vector2i(b.round())])
		if spur.is_empty():return {}
		# No garage spur may cross the racing line.
		for i in range(2):
			for j in range(main.size()-1):
				if P.segment_clearance(Vector2(spur.points[i]),Vector2(spur.points[i+1]),Vector2(main[j]),Vector2(main[j+1]))<P.MIN_CLEARANCE_MM:return {}
		spur["in_mm"]=station-SPUR_HALF;spur["out_mm"]=station+SPUR_HALF;spur["dock_mm"]=int(spur.stations[1])
		net.spurs[team]=spur
	return net

static func initial(net:Dictionary)->Dictionary:
	return {"schema":4,"net":net,"entries":0,"exits":0,"services":0,"prevented_release_ticks":0,"unsafe_releases":0,"merge_yield_ticks":0,"limit_samples":0,"hard_stop_samples":0,"fault_kinds":{},"fault_examples":[],"fast_lane_overlap_samples":0,"lateral_hold_samples":0,"queue_cap_samples":0}

static func enter(car:Dictionary,x:Dictionary)->void:
	var net:Dictionary=x.net
	var d:Dictionary=car.dynamics
	var base:int=(int(car.pit_requested_lap)-1)*int(net.lap_mm)
	var excess:int=maxi(0,int(d.distance_mm)-base-int(net.track_entry_mm))
	var local:int=mini(int(net.pit.length_mm),excess*int(net.pit.length_mm)/(int(net.track_exit_mm)-int(net.track_entry_mm)))
	car[ACTOR]={"phase":"IN","s_mm":local,"spur_mm":0,"base_mm":base,"speed_mm_s":int(d.speed_mm_s),"remainder":0,"service_left":0,"merge_committed":false}
	car.pit_stage="PIT_IN";car.hyper.pit_remaining=0
	x.entries=int(x.entries)+1
	if int(d.speed_mm_s)>LIMIT:
		x.limit_samples=int(x.limit_samples)+1;record_fault(x,"ENTRY_OVERSPEED",car[ACTOR],int(d.speed_mm_s),LIMIT)

static func projection(net:Dictionary,a:Dictionary,team:String)->int:
	var s:int=int(a.s_mm)
	if a.phase in ["DOCK","SERVICE","RELEASE","UNDOCK"]:
		var spur:Dictionary=net.spurs[team]
		s=int(spur.in_mm)+int(a.spur_mm)*(int(spur.out_mm)-int(spur.in_mm))/int(spur.length_mm)
	return int(a.base_mm)+int(net.track_entry_mm)+s*(int(net.track_exit_mm)-int(net.track_entry_mm))/int(net.pit.length_mm)

static func position(net:Dictionary,a:Dictionary,team:String)->Vector2:
	if a.phase in ["DOCK","SERVICE","RELEASE","UNDOCK"]:return P.point_at(net.spurs[team],int(a.spur_mm))
	return P.point_at(net.pit,int(a.s_mm))

static func sync(car:Dictionary,net:Dictionary)->void:
	var a:Dictionary=car[ACTOR]
	car.dynamics.distance_mm=projection(net,a,str(car.team))
	car.dynamics.speed_mm_s=int(a.speed_mm_s)
	car.progress_units=int(int(car.dynamics.distance_mm)*1000000/int(net.lap_mm))

# Approach is governed by a conservative low-downforce braking envelope.
# A late pit order must use a future lap if the entrance is no longer reachable
# at the specified speed; the current lap is never silently teleported.
static func entry_target(gap:int)->int:
	return mini(106000,D.isqrt(ENTRY_TARGET*ENTRY_TARGET+2*ENTRY_BRAKE*maxi(0,gap-ENTRY_BUFFER)))

static func entry_eligible(car:Dictionary,net:Dictionary,lap_number:int)->bool:
	var gap:int=(lap_number-1)*int(net.lap_mm)+int(net.track_entry_mm)-int(car.dynamics.distance_mm)
	return gap>0 and int(car.dynamics.speed_mm_s)<=entry_target(maxi(0,gap-22000))

static func entry_cap(car:Dictionary,net:Dictionary,field:Array=[])->int:
	if int(car.pit_requested_lap)<=0 or car.pit_stage!="TRACK":return 106000
	var entry:int=(int(car.pit_requested_lap)-1)*int(net.lap_mm)+int(net.track_entry_mm)
	var gap:int=entry-int(car.dynamics.distance_mm)
	if gap<0:return 106000
	var cap:int=entry_target(gap)
	# Approach to the one shared entry lane: include cars already on it and
	# other pit-bound cars approaching the same entrance. No general track hold.
	if gap>ENTRY_QUEUE_PREVIEW:return cap
	for row in field:
		if int(row.id)==int(car.id):continue
		var separation:int=-1
		if row.route=="pit":
			separation=gap+int(row.s_mm)
		elif row.route=="main" and int(row.get("requested_lap",0))==int(car.pit_requested_lap):
			var ahead:int=int(row.distance_mm)-int(car.dynamics.distance_mm)
			if ahead>0 and ahead<=gap:separation=ahead
		if separation<0 or separation>ENTRY_QUEUE_PREVIEW:continue
		# Fixed conservative stopping envelope; do not assume the next car
		# keeps moving through the connector.
		var free:int=maxi(0,separation-GAP-3000)
		cap=mini(cap,D.isqrt(2*ENTRY_BRAKE*free))
	return cap

static func freeze(roster:Array)->Array:
	var result:Array=[]
	for car in roster:
		if bool(car.finished):continue
		var row:Dictionary={"id":int(car.id),"team":str(car.team),"route":"main","distance_mm":int(car.dynamics.distance_mm),"speed_mm_s":int(car.dynamics.speed_mm_s),"lateral_mm":int(car.mega_30.lateral_mm),"requested_lap":int(car.pit_requested_lap)}
		if car.has(ACTOR):
			var a:Dictionary=car[ACTOR]
			row["route"]="pit" if a.phase in ["IN","QUEUE","OUT"] else "garage"
			row["phase"]=str(a.phase);row["s_mm"]=int(a.s_mm);row["speed_mm_s"]=int(a.speed_mm_s)
			row["merge_committed"]=bool(a.merge_committed)
		result.append(row)
	return result

static func busy(team:String,id:int,roster:Array)->bool:
	for car in roster:
		if int(car.id)!=id and not bool(car.finished) and str(car.team)==team and car.has(ACTOR) and car[ACTOR].phase in ["DOCK","SERVICE","RELEASE","UNDOCK"]:return true
	return false

# Reserve the downstream lane station while an authorized garage car is
# undocking. A frozen roster avoids a different prediction by actor order.
static func lane_gap(a:Dictionary,id:int,field:Array,net:Dictionary={}) -> int:
	var gap:int=10000000
	for row in field:
		if int(row.id)==id:continue
		var station:int=-1
		if row.route=="pit":station=int(row.s_mm)
		elif not net.is_empty() and row.get("phase","")=="UNDOCK":station=int(net.spurs[str(row.team)].out_mm)
		if station<0:continue
		var delta:int=station-int(a.s_mm)
		if delta>0 or (delta==0 and int(row.id)<id):gap=mini(gap,delta)
	return gap

static func record_fault(x:Dictionary,kind:String,a:Dictionary,old:int,target:int)->void:
	x.fault_kinds[kind]=int(x.fault_kinds.get(kind,0))+1
	if x.fault_examples.size()<32:
		x.fault_examples.append({"kind":kind,"phase":str(a.phase),"s_mm":int(a.s_mm),"spur_mm":int(a.spur_mm),"old_speed":old,"target_speed":target})

# Twenty-millisecond integration resolves approach to a fixed terminal point.
# The envelope uses a smaller planned braking force than the actual limit;
# this reserves capacity for changes to traffic. Count any impossible terminal
# stop, including cases where final speed could not physically reach zero.
static func move(a:Dictionary,key:String,limit:int,cap:int,stop:bool,x:Dictionary)->bool:
	for i in range(200/SUBSTEP_MS):
		var remaining:int=maxi(0,limit-int(a[key]))
		var old:int=int(a.speed_mm_s)
		var target:int=cap
		if stop:
			target=mini(target,D.isqrt(2*PLAN_BRAKE*maxi(0,remaining-150)))
			if remaining<=150:target=mini(cap,maxi(50,remaining*10))
		var next:int=mini(old+ACCEL*SUBSTEP_MS/1000,target) if old<=target else maxi(target,old-BRAKE*SUBSTEP_MS/1000)
		var numerator:int=(old+next)*SUBSTEP_MS/2+int(a.remainder)
		var ds:int=numerator/1000
		a.remainder=numerator%1000
		if ds>=remaining:
			a[key]=limit;a.remainder=0
			if stop:
				if old>BRAKE*SUBSTEP_MS/1000:
					x.hard_stop_samples=int(x.hard_stop_samples)+1
					record_fault(x,"TERMINAL_BRAKE_"+str(a.phase),a,old,0)
				a.speed_mm_s=0
			else:a.speed_mm_s=next
			return true
		a[key]=int(a[key])+ds;a.speed_mm_s=next
	return false

static func merge_clear(net:Dictionary,car:Dictionary,roster:Array,horizon_ms:int=1000)->bool:
	var exit:int=posmod(int(net.track_exit_mm),int(net.lap_mm))
	var lap:int=int(net.lap_mm)
	for other in roster:
		if int(other.id)==int(car.id) or bool(other.finished) or other.pit_stage!="TRACK":continue
		var delta:int=posmod(int(other.dynamics.distance_mm)-exit+lap/2,lap)-lap/2
		if delta>=0 and delta<10000:return false
		if delta<0 and -delta<10000+int(other.dynamics.speed_mm_s)*horizon_ms/1000+4000*horizon_ms*horizon_ms/2000000:return false
	return true

static func release_clear(net:Dictionary,car:Dictionary,field:Array,roster:Array)->bool:
	var spur:Dictionary=net.spurs[str(car.team)]
	var station:int=int(spur.out_mm)
	for row in field:
		if int(row.id)==int(car.id) or row.route!="pit":continue
		var s:int=int(row.s_mm);var speed:int=int(row.speed_mm_s)
		var delta:int=station-s
		if absi(delta)<GAP:return false
		if delta<=-GAP:continue
		# A reservation is a virtual stationary leader at the merge station.
		# An upstream car may yield only if it already has enough room to
		# brake. A stopped queue behind a free station must not block release.
		var reaction:int=speed*RELEASE_REACTION_MS/1000
		var braking:int=(speed*speed+2*PLAN_BRAKE-1)/(2*PLAN_BRAKE)
		if delta<GAP+reaction+braking+1000:return false
	for other in roster:
		if int(other.id)==int(car.id) or bool(other.finished) or not other.has(ACTOR):continue
		if other[ACTOR].phase=="UNDOCK" and absi(int(net.spurs[str(other.team)].out_mm)-station)<2*GAP:return false
	return true

static func advance(car:Dictionary,x:Dictionary,field:Array,roster:Array)->Array[String]:
	var net:Dictionary=x.net;var a:Dictionary=car[ACTOR];var spur:Dictionary=net.spurs[str(car.team)]
	var events:Array[String]=[]
	match str(a.phase):
		"IN","QUEUE","OUT":
			var goal:int=int(spur.in_mm) if a.phase!="OUT" else int(net.pit.length_mm)
			var allowed:bool=true
			if a.phase=="OUT":
				var hold:int=int(net.pit.length_mm)-MERGE_HOLD_MM
				if not bool(a.merge_committed) and int(a.s_mm)>=hold-5000 and merge_clear(net,car,roster,3500):a.merge_committed=true
				allowed=bool(a.merge_committed)
				if not allowed:
					goal=maxi(int(a.s_mm),hold)
					if goal-int(a.s_mm)<60000:x.merge_yield_ticks=int(x.merge_yield_ticks)+1
			var gap:int=lane_gap(a,int(car.id),field,net)
			var traffic_goal:int=maxi(int(a.s_mm),int(a.s_mm)+gap-GAP)
			var stop:bool=a.phase!="OUT" or not allowed or traffic_goal<goal
			goal=mini(goal,traffic_goal)
			var arrived:bool=move(a,"s_mm",goal,LIMIT,stop,x)
			if int(a.speed_mm_s)>LIMIT:
				x.limit_samples=int(x.limit_samples)+1;record_fault(x,"PIT_OVERSPEED",a,int(a.speed_mm_s),LIMIT)
			if arrived and a.phase!="OUT" and int(a.s_mm)==int(spur.in_mm):
				if busy(str(car.team),int(car.id),roster):a.phase="QUEUE";car.pit_stage="PIT_WAIT"
				else:a.phase="DOCK";a.spur_mm=0;car.pit_stage="PIT_IN"
			elif arrived and a.phase=="OUT" and int(a.s_mm)==int(net.pit.length_mm) and allowed and merge_clear(net,car,roster):
				sync(car,net);car.pit_stage="TRACK";car.pit_requested_lap=0;car.pit_order_source="";car.pit_target=""
				car.hyper.drs_active=false;car.hyper.drs_armed=[]
				car.mega_30.lateral_mm=0
				car.erase(ACTOR);x.exits=int(x.exits)+1;events.append("hyper_pit_exit")
				return events
			elif arrived and a.phase=="OUT" and int(a.s_mm)==int(net.pit.length_mm):
				if int(a.speed_mm_s)>0:
					x.hard_stop_samples=int(x.hard_stop_samples)+1;record_fault(x,"MERGE_RESERVATION_LOST",a,int(a.speed_mm_s),0)
				a.speed_mm_s=0;a.merge_committed=false
		"DOCK":
			if move(a,"spur_mm",int(spur.dock_mm),GARAGE_SPEED,true,x):
				a.phase="SERVICE";car.pit_stage="PIT_SERVICE"
				a.service_left=int(car.hyper.get("service_ticks",15))+(4 if int(car.mega_30.damage)>0 else 0)
				events.append("hyper_pit_service_start")
		"SERVICE":
			a.service_left=maxi(0,int(a.service_left)-1)
			if int(a.service_left)==0:
				car.tire=str(car.pit_target);car.dynamics.wear_micro=0;car.dynamics.wear_remainder=0
				car.hyper.pit_count=int(car.hyper.pit_count)+1;car.hyper.last_pit_lap=int(car.pit_requested_lap)
				if not str(car.tire) in car.hyper.compounds_used:car.hyper.compounds_used.append(str(car.tire))
				a.phase="RELEASE";car.pit_stage="PIT_OUT";x.services=int(x.services)+1;events.append("hyper_pit_serviced")
		"RELEASE":
			if release_clear(net,car,field,roster):a.phase="UNDOCK";events.append("hyper_pit_safe_release")
			else:x.prevented_release_ticks=int(x.prevented_release_ticks)+1
		"UNDOCK":
			# Once committed, reserve the fast-lane merge station. Do not
			# reset speed on every new clearance sample.
			if move(a,"spur_mm",int(spur.length_mm),GARAGE_SPEED,false,x):
				var gap_at_merge:bool=true
				for row in field:
					if int(row.id)!=int(car.id) and row.route=="pit" and absi(int(row.s_mm)-int(spur.out_mm))<GAP:gap_at_merge=false
				if not gap_at_merge:
					x.unsafe_releases=int(x.unsafe_releases)+1
					record_fault(x,"UNSAFE_GARAGE_MERGE",a,int(a.speed_mm_s),0)
					events.append("hyper_pit_unsafe_release")
				a.phase="OUT";a.s_mm=int(spur.out_mm)
	sync(car,net)
	return events

# Audit actual settled pit-lane separation, not the sporting projection.
# Garage-spur/world-space intersection is a separate future geometry check.
static func audit_lane(x:Dictionary,roster:Array)->void:
	var rows:Array=[]
	for car in roster:
		if bool(car.finished) or not car.has(ACTOR):continue
		if car[ACTOR].phase in ["IN","QUEUE","OUT"]:
			rows.append([int(car[ACTOR].s_mm),int(car.id),car[ACTOR]])
	rows.sort_custom(func(a:Array,b:Array)->bool:return int(a[1])<int(b[1]) if int(a[0])==int(b[0]) else int(a[0])<int(b[0]))
	for i in range(1,rows.size()):
		var gap:int=int(rows[i][0])-int(rows[i-1][0])
		if gap<P.CAR_LENGTH_MM:
			x.fast_lane_overlap_samples=int(x.fast_lane_overlap_samples)+1
			record_fault(x,"PIT_FAST_LANE_OVERLAP",rows[i-1][2],int(rows[i-1][2].speed_mm_s),int(rows[i][2].speed_mm_s))

static func valid(x:Variant,profile:Array,lap:int,code:String,roster:Array,tick:int)->bool:
	if not x is Dictionary or typeof(x.get("schema"))!=TYPE_INT or x.schema!=4:return false
	var expected:Dictionary=build(profile,lap,code,roster)
	if expected.is_empty() or x.get("net")!=expected:return false
	for key in ["entries","exits","services","prevented_release_ticks","unsafe_releases","merge_yield_ticks","limit_samples","hard_stop_samples","fast_lane_overlap_samples","lateral_hold_samples","queue_cap_samples"]:
		if typeof(x.get(key))!=TYPE_INT or int(x[key])<0 or int(x[key])>tick*30:return false
	if int(x.exits)>int(x.services) or int(x.services)>int(x.entries):return false
	if not x.get("fault_kinds") is Dictionary or not x.get("fault_examples") is Array or x.fault_examples.size()>32:return false
	for key in x.fault_kinds:
		if typeof(x.fault_kinds[key])!=TYPE_INT or int(x.fault_kinds[key])<=0 or int(x.fault_kinds[key])>tick*30:return false
	var active:int=0
	for car in roster:
		if car.has(ACTOR):
			active+=1
			var a:Variant=car[ACTOR]
			if not a is Dictionary or not a.has_all(["phase","s_mm","spur_mm","base_mm","speed_mm_s","remainder","service_left","merge_committed"]):return false
			if typeof(a.merge_committed)!=TYPE_BOOL:return false
			if str(a.phase) not in ["IN","QUEUE","DOCK","SERVICE","RELEASE","UNDOCK","OUT"]:return false
			for key in ["s_mm","spur_mm","base_mm","speed_mm_s","remainder","service_left"]:
				if typeof(a[key])!=TYPE_INT or int(a[key])<0:return false
			if int(a.s_mm)>int(expected.pit.length_mm) or int(a.spur_mm)>int(expected.spurs[str(car.team)].length_mm) or int(a.remainder)>=1000 or int(a.speed_mm_s)>106000 or int(a.service_left)>24:return false
			if int(a.base_mm)%lap!=0 or projection(expected,a,str(car.team))!=int(car.dynamics.distance_mm):return false
			if car.pit_stage=="TRACK":return false
		elif not bool(car.finished) and car.pit_stage not in ["TRACK","ENTRY_OBSERVED"]:return false
	return active==int(x.entries)-int(x.exits)
