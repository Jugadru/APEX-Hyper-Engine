extends RefCounted
## REV3B isolated laboratory: independent route coordinates in millimetres.
## No implicit use of track progress as pit position. No kernel mutation.
const MIN_CLEARANCE_MM:=8000
const CAR_LENGTH_MM:=5000
const PIT_LIMIT_MM_S:=27777 # configurable fixture limit, not a historical claim
const MAX_SPEED_MM_S:=106000
const STEP_MS:=200

static func route(raw:Array)->Dictionary:
	if raw.size()<2 or raw.size()>1024:return {}
	var points:Array[Vector2i]=[]
	var stations:Array[int]=[0]
	var length:int=0
	for item in raw:
		if not item is Vector2i or absi(item.x)>30000000 or absi(item.y)>30000000:return {}
		if not points.is_empty():
			var segment:int=roundi(Vector2(item-points[-1]).length())
			if segment<=0:return {}
			length+=segment;stations.append(length)
		points.append(item)
	return {"points":points,"stations":stations,"length_mm":length,"closed":points[0]==points[-1]}

static func point_at(r:Dictionary,s:int)->Vector2:
	var pos:int=clampi(s,0,int(r.length_mm))
	var stations:Array=r.stations
	var i:int=clampi(stations.bsearch(pos,true)-1,0,stations.size()-2)
	var u:float=float(pos-int(stations[i]))/float(int(stations[i+1])-int(stations[i]))
	return Vector2(r.points[i]).lerp(Vector2(r.points[i+1]),u)

static func segment_clearance(a:Vector2,b:Vector2,c:Vector2,d:Vector2)->float:
	if Geometry2D.segment_intersects_segment(a,b,c,d)!=null:return 0.0
	return minf(minf(a.distance_to(Geometry2D.get_closest_point_to_segment(a,c,d)),b.distance_to(Geometry2D.get_closest_point_to_segment(b,c,d))),minf(c.distance_to(Geometry2D.get_closest_point_to_segment(c,a,b)),d.distance_to(Geometry2D.get_closest_point_to_segment(d,a,b))))

# The authored pit route must join track only through explicit connector zones.
# The interior (between first and last segment) cannot cut across the track.
# Supports open fixtures and closed main polylines with unwrapped exit anchors.
# Track assets must supply circuit-specific coordinates, not generic percentages.
static func topology(main_points:Array,pit_points:Array,entry_mm:int,exit_mm:int,stalls:Dictionary)->Dictionary:
	var main:Dictionary=route(main_points);var pit:Dictionary=route(pit_points)
	if main.is_empty() or pit.is_empty() or pit_points.size()<4:return {}
	if entry_mm<0 or entry_mm>=int(main.length_mm) or exit_mm<=entry_mm:return {}
	if exit_mm>int(main.length_mm)+(entry_mm-1 if bool(main.closed) else 0):return {}
	var exit_local:int=posmod(exit_mm,int(main.length_mm)) if bool(main.closed) else exit_mm
	if point_at(main,entry_mm).distance_to(Vector2(pit.points[0]))>1.0 or point_at(main,exit_local).distance_to(Vector2(pit.points[-1]))>1.0:return {}
	for i in range(1,pit.points.size()-2):
		var a:=Vector2(pit.points[i]);var b:=Vector2(pit.points[i+1])
		for j in range(main.points.size()-1):
			if segment_clearance(a,b,Vector2(main.points[j]),Vector2(main.points[j+1]))<MIN_CLEARANCE_MM:return {}
	# Explicit connector segments may touch the main only at their own endpoint.
	# Reject crossing unrelated main segments (endpoint tolerance for anchor).
	for i in [0,pit.points.size()-2]:
		var anchor:Vector2=point_at(main,entry_mm if i==0 else exit_local)
		var a:=Vector2(pit.points[i]);var b:=Vector2(pit.points[i+1])
		for j in range(main.points.size()-1):
			var m:=Vector2(main.points[j]);var n:=Vector2(main.points[j+1])
			var cross:Variant=Geometry2D.segment_intersects_segment(a,b,m,n)
			if cross!=null and Vector2(cross).distance_to(anchor)>1.0:return {}
			if segment_clearance(a,b,m,n)<1.0 and cross==null:
				# Collinear overlap is not a separate access connector.
				if m.distance_to(Geometry2D.get_closest_point_to_segment(m,a,b))<1.0 and m.distance_to(anchor)>1.0:return {}
				if n.distance_to(Geometry2D.get_closest_point_to_segment(n,a,b))<1.0 and n.distance_to(anchor)>1.0:return {}
	var slots:Dictionary={}
	for team in stalls:
		var s:Variant=stalls[team]
		if typeof(s)!=TYPE_INT or int(s)<=int(pit.stations[1]) or int(s)>=int(pit.stations[-2]):return {}
		for used in slots.values():
			if absi(int(used)-int(s))<CAR_LENGTH_MM:return {}
		slots[team]=s
	return {"main":main,"pit":pit,"entry_mm":entry_mm,"exit_mm":exit_mm,"stalls":slots}

static func actor(route_id:String,s:int,speed:int)->Dictionary:
	return {"route":route_id,"s_mm":s,"speed_mm_s":speed,"remainder":0,"entry_base_mm":0}

# Physics and presentation use this same world coordinate, independent of
# sporting projection. Garage offsets belong to authored route geometry later.
static func world_position(net:Dictionary,x:Dictionary)->Vector2:
	var r:Dictionary=net[str(x.route)]
	var s:int=int(x.s_mm)
	if x.route=="main" and bool(r.closed):s=posmod(s,int(r.length_mm))
	return point_at(r,s)

static func sporting_projection(net:Dictionary,x:Dictionary)->int:
	if x.route=="main":return int(x.s_mm)
	return int(x.entry_base_mm)+int(net.entry_mm)+int(int(x.s_mm)*(int(net.exit_mm)-int(net.entry_mm))/int(net.pit.length_mm))

static func enter_pit(net:Dictionary,x:Dictionary)->bool:
	if x.route!="main":return false
	var s:int=int(x.s_mm)
	var local:int=posmod(s,int(net.main.length_mm)) if bool(net.main.closed) else s
	if local!=int(net.entry_mm):return false
	x.entry_base_mm=s-local;x.route="pit";x.s_mm=0
	return true

# Constant-speed 200ms lab motion only. Enter/exit at endpoints and preserve
# residual tick time; no jump back to the track entry coordinate.
static func advance(net:Dictionary,x:Dictionary)->void:
	var cap:int=PIT_LIMIT_MM_S if x.route=="pit" else MAX_SPEED_MM_S
	var speed:int=clampi(int(x.speed_mm_s),0,cap)
	var numerator:int=speed*STEP_MS+int(x.remainder)
	var ds:int=numerator/1000
	x.remainder=numerator%1000
	x.speed_mm_s=speed
	if x.route=="pit" and int(x.s_mm)+ds>=int(net.pit.length_mm):
		var excess:int=int(x.s_mm)+ds-int(net.pit.length_mm)
		x.route="main";x.s_mm=int(x.entry_base_mm)+int(net.exit_mm)+excess
		if not bool(net.main.closed):x.s_mm=mini(int(net.main.length_mm),int(x.s_mm))
	elif x.route=="main" and bool(net.main.closed):x.s_mm=int(x.s_mm)+ds
	else:x.s_mm=mini(int(net[str(x.route)].length_mm),int(x.s_mm)+ds)

# Garage release checks traffic in the pit fast lane at that garage's merge
# station. It must not use unrelated main-track traffic. The interval is a
# conservative footprint plus travel over the planned merge duration.
static func garage_release(net:Dictionary,team:String,roster:Array,own_id:int,merge_ms:int)->Dictionary:
	if not net.stalls.has(team) or merge_ms<=0 or merge_ms>5000:return {"safe":false,"reason":"INVALID_GEOMETRY","conflicts":[]}
	var station:int=int(net.stalls[team])
	var conflicts:Array[int]=[]
	for car in roster:
		if int(car.id)==own_id or bool(car.get("finished",false)) or str(car.route)!="pit":continue
		var start:int=int(car.s_mm)
		var speed:int=clampi(int(car.speed_mm_s),0,PIT_LIMIT_MM_S)
		var end:int=start+speed*merge_ms/1000
		if start<=station+CAR_LENGTH_MM and end>=station-CAR_LENGTH_MM:conflicts.append(int(car.id))
	conflicts.sort()
	return {"safe":conflicts.is_empty(),"reason":"CLEAR" if conflicts.is_empty() else "PIT_FAST_LANE_CONFLICT","conflicts":conflicts}

# Distinguish a prevented unsafe release from an actual committed unsafe
# release. This is evidence, not an automatic penalty or random event.
static func release_evidence(decision:Dictionary,committed:bool)->String:
	if decision.reason=="INVALID_GEOMETRY":return "INVALID_GEOMETRY"
	if bool(decision.safe):return "SAFE_RELEASE" if committed else "NOT_RELEASED"
	return "UNSAFE_RELEASE" if committed else "PREVENTED_RELEASE"
