extends RefCounted
## Rev16 REV2: swept overlap and predictive longitudinal traffic protection.
## Evidence only: no impulse, damage, blame, retirement or position correction.
const KEY:="contact_3065"
const LENGTH_MM:=5000
const WIDTH_MM:=1800
const MAX_STEP_MM:=22000
const SEARCH_MM:=LENGTH_MM+MAX_STEP_MM
const MAX_HISTORY:=256
const FRACTION:=1000000
const PREVIEW_MM:=180000
const BUFFER_MM:=10000
const MAX_SPEED:=106000
const D=preload("res://experimental/hyper2/dynamics_23.gd")
const EVIDENCE:=["INITIAL_OVERLAP","BOUNDARY_ENTRY","CENTER_CROSSING"]
static func initial(prevention:bool=true)->Dictionary:
	return {"schema":2,"prevention":prevention,"total":0,"evicted":0,"active":{},"history":[],"skipped_motion":0,"evidence":{"INITIAL_OVERLAP":0,"BOUNDARY_ENTRY":0,"CENTER_CROSSING":0},"cap_samples":0,"brake_demands":0,"crossing_samples":0}


static func snapshot(roster:Array)->Dictionary:
	var rows:Dictionary={}
	for car in roster:
		if bool(car.finished) or str(car.pit_stage)!="TRACK" or int(car.progress_units)<=0:continue
		rows[int(car.id)]=[int(car.dynamics.distance_mm),int(car.mega_30.lateral_mm)]
	return rows

static func pair_key(a:int,b:int)->String:
	return "%d:%d"%[mini(a,b),maxi(a,b)]

static func axis_interval(start:int,delta:int,limit:int)->Array:
	# Inclusive bounds on normalized tick time; inward rounding avoids expanding contact.
	if delta==0:return [0,FRACTION] if absi(start)<=limit else []
	var t1:float=float(-limit-start)*FRACTION/float(delta)
	var t2:float=float(limit-start)*FRACTION/float(delta)
	var lo:int=maxi(0,ceili(minf(t1,t2)));var hi:int=mini(FRACTION,floori(maxf(t1,t2)))
	return [lo,hi] if lo<=hi else []

static func sweep(a0:Array,a1:Array,b0:Array,b1:Array,lap:int)->Dictionary:
	var longitudinal:int=posmod(int(b0[0])-int(a0[0])+lap/2,lap)-lap/2
	var dx:int=(int(b1[0])-int(b0[0]))-(int(a1[0])-int(a0[0]))
	var lateral:int=int(b0[1])-int(a0[1])
	var dy:int=(int(b1[1])-int(b0[1]))-(int(a1[1])-int(a0[1]))
	var ix:Array=axis_interval(longitudinal,dx,LENGTH_MM)
	var iy:Array=axis_interval(lateral,dy,WIDTH_MM)
	if ix.is_empty() or iy.is_empty():return {}
	var enter:int=maxi(int(ix[0]),int(iy[0]));var leave:int=mini(int(ix[1]),int(iy[1]))
	if enter>leave:return {}
	# Crossing of longitudinal centers while lateral envelopes overlap is a
	# solver penetration diagnostic, not a confirmed real impact.
	var end_long:int=longitudinal+dx
	var crossed:bool=false
	if longitudinal!=0 and dx!=0 and ((longitudinal<0 and end_long>=0) or (longitudinal>0 and end_long<=0)):
		var crossing:float=-float(longitudinal)*FRACTION/float(dx)
		crossed=crossing>=float(enter)-1.0 and crossing<=float(leave)+1.0
	var evidence:String="CENTER_CROSSING" if crossed else ("INITIAL_OVERLAP" if enter==0 else "BOUNDARY_ENTRY")
	return {"evidence":evidence,"start_long_mm":longitudinal,"end_long_mm":end_long,"enter_ppm":enter,"exit_ppm":leave,"kind":"INITIAL_OVERLAP" if enter==0 else ("LONGITUDINAL" if int(ix[0])>int(iy[0]) else ("LATERAL" if int(iy[0])>int(ix[0]) else "COMBINED")),"relative_long_mm_s":absi(dx)*5,"relative_lat_mm_s":absi(dy)*5,"end_overlap":leave==FRACTION}

static func observe(x:Dictionary,before:Dictionary,after:Dictionary,lap:int,tick:int,audit:Dictionary={})->void:
	var rows:Array=[]
	for id in before:
		if not after.has(id):continue
		var movement:int=int(after[id][0])-int(before[id][0])
		if movement<0 or movement>MAX_STEP_MM or absi(int(after[id][1])-int(before[id][1]))>280:
			x.skipped_motion=int(x.skipped_motion)+1;continue
		rows.append([posmod(int(before[id][0]),lap),int(id)])
	rows.sort_custom(func(a:Array,b:Array)->bool:return int(a[1])<int(b[1]) if a[0]==b[0] else int(a[0])<int(b[0]))
	var pairs:Dictionary={}
	for i in range(rows.size()):
		for offset in range(1,rows.size()):
			var j:int=(i+offset)%rows.size()
			var gap:int=int(rows[j][0])-int(rows[i][0])
			if j<=i:gap+=lap
			if gap>SEARCH_MM:break
			var a:int=mini(int(rows[i][1]),int(rows[j][1]));var b:int=maxi(int(rows[i][1]),int(rows[j][1]))
			pairs[pair_key(a,b)]=[a,b]
	var keys:Array=pairs.keys();keys.sort()
	var active:Dictionary={}
	for key in keys:
		var pair:Array=pairs[key];var a:int=int(pair[0]);var b:int=int(pair[1])
		var hit:Dictionary=sweep(before[a],after[a],before[b],after[b],lap)
		if hit.is_empty():continue
		if hit.evidence=="CENTER_CROSSING":
			x.crossing_samples=int(x.crossing_samples)+1
			if audit.has("enabled"):record_crossing(audit,hit,a,b,before,after,lap,tick,x.active.has(key))
		if bool(hit.end_overlap):active[key]=pair
		if x.active.has(key) and int(hit.enter_ppm)==0:continue
		x.total=int(x.total)+1
		x.evidence[hit.evidence]=int(x.evidence[hit.evidence])+1
		hit["id"]=int(x.total);hit["tick"]=tick;hit["a"]=a;hit["b"]=b
		x.history.append(hit)
		if x.history.size()>MAX_HISTORY:x.history.pop_front();x.evicted=int(x.evicted)+1
	x.active=active

static func valid(x:Variant,roster:Array,tick:int)->bool:
	if not x is Dictionary or not x.has_all(initial().keys()):return false
	if typeof(x.get("schema"))!=TYPE_INT or int(x.schema)!=2 or typeof(x.get("prevention"))!=TYPE_BOOL:return false
	for key in ["total","evicted","skipped_motion","cap_samples","brake_demands","crossing_samples"]:
		if typeof(x[key])!=TYPE_INT or int(x[key])<0:return false
	if not x.history is Array or not x.active is Dictionary or x.history.size()>MAX_HISTORY or x.active.size()>435:return false
	if int(x.total)!=int(x.evicted)+x.history.size() or int(x.total)>tick*435 or int(x.skipped_motion)>tick*30:return false
	if int(x.cap_samples)>tick*30 or int(x.brake_demands)>int(x.cap_samples):return false
	if not bool(x.prevention) and int(x.cap_samples)!=0:return false
	if not x.evidence is Dictionary or x.evidence.size()!=EVIDENCE.size() or not x.evidence.has_all(EVIDENCE):return false
	var sum:int=0
	for key in EVIDENCE:
		if typeof(x.evidence[key])!=TYPE_INT or int(x.evidence[key])<0:return false
		sum+=int(x.evidence[key])
	if sum!=int(x.total) or int(x.crossing_samples)<int(x.evidence.CENTER_CROSSING) or int(x.crossing_samples)>tick*435:return false
	var ids:Dictionary={}
	for car in roster:
		if not car is Dictionary or typeof(car.get("id"))!=TYPE_INT:return false
		ids[int(car.id)]=true
	for key in x.active:
		var p:Variant=x.active[key]
		if not p is Array or p.size()!=2 or typeof(p[0])!=TYPE_INT or typeof(p[1])!=TYPE_INT:return false
		if not ids.has(p[0]) or not ids.has(p[1]) or p[0]>=p[1] or key!=pair_key(p[0],p[1]):return false
	var previous_tick:int=0
	for i in range(x.history.size()):
		var row:Variant=x.history[i]
		if not row is Dictionary:return false
		for key in ["id","tick","a","b","enter_ppm","exit_ppm","relative_long_mm_s","relative_lat_mm_s","start_long_mm","end_long_mm"]:
			if typeof(row.get(key))!=TYPE_INT:return false
		if int(row.id)!=int(x.evicted)+i+1 or int(row.tick)<1 or int(row.tick)<previous_tick or int(row.tick)>tick:return false
		previous_tick=int(row.tick)
		if not ids.has(row.a) or not ids.has(row.b) or int(row.a)>=int(row.b):return false
		if int(row.enter_ppm)<0 or int(row.exit_ppm)<int(row.enter_ppm) or int(row.exit_ppm)>FRACTION:return false
		if typeof(row.get("end_overlap"))!=TYPE_BOOL or bool(row.end_overlap)!=(int(row.exit_ppm)==FRACTION):return false
		if row.get("kind") not in ["INITIAL_OVERLAP","LONGITUDINAL","LATERAL","COMBINED"] or (row.kind=="INITIAL_OVERLAP")!=(int(row.enter_ppm)==0):return false
		if row.get("evidence") not in EVIDENCE:return false
		if (row.evidence=="INITIAL_OVERLAP" and int(row.enter_ppm)!=0) or (row.evidence=="BOUNDARY_ENTRY" and int(row.enter_ppm)==0):return false
		if row.evidence=="CENTER_CROSSING" and not ((int(row.start_long_mm)<0 and int(row.end_long_mm)>=0) or (int(row.start_long_mm)>0 and int(row.end_long_mm)<=0)):return false
		if absi(int(row.end_long_mm)-int(row.start_long_mm))*5!=int(row.relative_long_mm_s):return false
		if int(row.relative_long_mm_s)<0 or int(row.relative_long_mm_s)>MAX_STEP_MM*5 or int(row.relative_lat_mm_s)<0 or int(row.relative_lat_mm_s)>2800:return false
	return true

# Predictive target cap, not a position clamp. Relative reaction allowance
# uses existing driver reaction_ticks as a safety horizon, not a new delay.
# Brake availability is sampled from the previous settled axle budget.
static func rear_cap(gap:int,leader_speed:int,brake:int,reaction_ms:int)->int:
	var free:int=maxi(0,gap-BUFFER_MM)
	var a:int=clampi(brake,1500,18000)
	var reserve:int=a*clampi(reaction_ms,200,600)/1000
	var v:int=clampi(leader_speed,0,MAX_SPEED)
	var cap:int=D.isqrt((v+reserve)*(v+reserve)+2*a*free)-reserve
	if gap<BUFFER_MM:cap=mini(cap,maxi(0,v-(BUFFER_MM-gap)*2))
	return clampi(cap,0,MAX_SPEED)

static func lateral_target(car:Dictionary)->int:
	var now:int=int(car.mega_30.lateral_mm)
	var target:int=int({"LEFT":-2200,"RIGHT":2200}.get(str(car.racecraft.lane),0))
	return now+clampi(target-now,-840,840)

static func corridors_conflict(a:Dictionary,b:Dictionary)->bool:
	var start:int=int(b.mega_30.lateral_mm)-int(a.mega_30.lateral_mm)
	var finish:int=lateral_target(b)-lateral_target(a)
	return mini(start,finish)<=WIDTH_MM and maxi(start,finish)>=-WIDTH_MM

static func brake_available(car:Dictionary)->int:
	var d:Dictionary=car.dynamics
	var mass:int=maxi(1,int(d.dry_mass_kg)+int(d.fuel_g)/1000)
	var force:int=int(d.tyres_304.brake_limit_n)
	# With no prior wheel sample use conservative 6 m/s².
	return 6000 if int(d.tyres_304.normal_n)<=0 else clampi(force*1000/mass,1500,18000)

# REV4 candidate, activated only with the independent pit network.
# Lateral steps are planned from one immutable snapshot. A blocked return
# holds the actual offset, never teleports it or changes the sporting phase.
const LATERAL_GUARD_MM:=2100
const LATERAL_LOOK_MS:=1600
const LATERAL_LONG_MARGIN:=13000
const QUEUE_LOOK_MIN_MM:=450000

static func eligible(car:Dictionary)->bool:
	return not bool(car.finished) and str(car.pit_stage)=="TRACK" and int(car.progress_units)>0

static func desired_step(car:Dictionary)->int:
	var goal:int=int({"LEFT":-2200,"RIGHT":2200}.get(str(car.racecraft.lane),0))
	return clampi(goal-int(car.mega_30.lateral_mm),-280,280)

static func lateral_long_conflict(a:Dictionary,b:Dictionary,lap:int)->bool:
	var dx:int=posmod(int(b.dynamics.distance_mm)-int(a.dynamics.distance_mm)+lap/2,lap)-lap/2
	var dv:int=int(b.dynamics.speed_mm_s)-int(a.dynamics.speed_mm_s)
	var finish:int=dx+dv*LATERAL_LOOK_MS/1000
	return mini(dx,finish)<=LATERAL_LONG_MARGIN and maxi(dx,finish)>=-LATERAL_LONG_MARGIN

static func plan_lateral(roster:Array,lap:int,network:Dictionary)->Dictionary:
	var rows:Array=[]
	var steps:Dictionary={};var desired:Dictionary={}
	for car in roster:
		if not eligible(car):continue
		rows.append(car);steps[int(car.id)]=desired_step(car);desired[int(car.id)]=steps[int(car.id)]
	rows.sort_custom(func(a:Dictionary,b:Dictionary)->bool:return int(a.id)<int(b.id))
	# Monotone rejection: each step can change only once, to zero. Re-evaluate
	# pairs when a third vehicle's blocked step removes expected clearance.
	for iteration in range(rows.size()+1):
		var blocked:Dictionary={}
		for i in range(rows.size()):
			var a:Dictionary=rows[i];var aid:int=int(a.id)
			for j in range(i+1,rows.size()):
				var b:Dictionary=rows[j];var bid:int=int(b.id)
				var start:int=int(b.mega_30.lateral_mm)-int(a.mega_30.lateral_mm)
				var finish:int=start+int(steps[bid])-int(steps[aid])
				if absi(finish)>=LATERAL_GUARD_MM or absi(finish)>=absi(start):continue
				if not lateral_long_conflict(a,b,lap):continue
				if start*int(steps[aid])>0:blocked[aid]=true
				if start*int(steps[bid])<0:blocked[bid]=true
		if blocked.is_empty():break
		for id in blocked:steps[id]=0
	for id in steps:
		if int(steps[id])!=int(desired[id]):network.lateral_hold_samples=int(network.lateral_hold_samples)+1
	return steps

static func physical_corridors_conflict(a:Dictionary,b:Dictionary,steps:Dictionary)->bool:
	var start:int=int(b.mega_30.lateral_mm)-int(a.mega_30.lateral_mm)
	var finish:int=start+3*(int(steps.get(int(b.id),0))-int(steps.get(int(a.id),0)))
	return mini(start,finish)<=WIDTH_MM+150 and maxi(start,finish)>=-WIDTH_MM-150

# A slow or braking queue is a different hazard from steady high-speed
# following. Reserve the leader's stopping distance under stronger braking
# and the follower's reaction distance under a conservative available budget.
# This is a target-speed envelope only, never a force/position override.
static func queue_preview(speed:int,brake:int,reaction_ms:int,lap:int)->int:
	var a:int=clampi(brake*65/100,1200,6000)
	var v:int=clampi(speed,0,MAX_SPEED)
	var stop:int=v*v/(2*a)+v*clampi(reaction_ms+400,600,1000)/1000+BUFFER_MM+2000
	# Limit to the forward half-lap: the other half is ambiguous local
	# traffic. A weak grip budget requires a much longer preview than 180 m.
	return mini(lap/2,maxi(QUEUE_LOOK_MIN_MM,stop+22000))

static func queue_cap(gap:int,leader_speed:int,brake:int,reaction_ms:int)->int:
	var a:int=clampi(brake*65/100,1200,6000)
	var v:int=clampi(leader_speed,0,MAX_SPEED)
	var free:int=maxi(0,gap-BUFFER_MM-2000)
	var leader_stop:int=v*v/36000
	var reserve:int=a*clampi(reaction_ms+400,600,1000)/1000
	var cap:int=clampi(D.isqrt(reserve*reserve+2*a*(free+leader_stop))-reserve,0,MAX_SPEED)
	# Integer-resolution standstill target, not an actual speed clamp.
	return 0 if cap<50 else cap

static func apply_caps(roster:Array,lap:int,x:Dictionary,audit:Dictionary={},network:Dictionary={},steps:Dictionary={})->void:
	if not bool(x.prevention):return
	var rows:Array=[]
	var original_caps:Dictionary={}
	for car in roster:
		if not eligible(car):continue
		rows.append([posmod(int(car.dynamics.distance_mm),lap),int(car.id),car])
		if not network.is_empty():original_caps[int(car.id)]=int(car.traffic_speed_cap_mm_s)
	rows.sort_custom(func(a:Array,b:Array)->bool:return int(a[1])<int(b[1]) if a[0]==b[0] else int(a[0])<int(b[0]))
	for i in range(rows.size()):
		var car:Dictionary=rows[i][2]
		var original:int=int(car.traffic_speed_cap_mm_s)
		var cap:int=original
		var binding:int=-1
		var speed:int=int(car.dynamics.speed_mm_s)
		var queue_bound:bool=false
		var brake:int=brake_available(car)
		var reaction:int=int(car.evolution.reaction_ticks)*200
		var preview:int=PREVIEW_MM if network.is_empty() else maxi(PREVIEW_MM,queue_preview(speed,brake,reaction,lap))
		for offset in range(1,rows.size()):
			var j:int=(i+offset)%rows.size()
			var gap:int=int(rows[j][0])-int(rows[i][0])
			if j<=i:gap+=lap
			if gap>preview:break
			var lead:Dictionary=rows[j][2]
			if not (physical_corridors_conflict(car,lead,steps) if not network.is_empty() else corridors_conflict(car,lead)):continue
			# Only use observed deceleration, not future commands.
			var v:int=maxi(0,int(lead.dynamics.speed_mm_s)+mini(0,int(lead.dynamics.dynamics_23.accel_mm_s2))/5)
			var proposed:int=rear_cap(gap,v,brake,reaction) if gap<=PREVIEW_MM else MAX_SPEED
			var queue_limited:bool=false
			if not network.is_empty():
				var lead_target:int=mini(v,int(original_caps[int(lead.id)]))
				# Near-stationary queues, rapidly closing traffic and pit-bound
				# braking are visible even outside the previous 180 m preview.
				if lead_target<=30000 and speed>=lead_target and (lead_target<=20000 or speed-lead_target>=12000):
					var qcap:int=queue_cap(gap,lead_target,brake,reaction)
					if qcap<proposed:proposed=qcap;queue_limited=true
			if proposed<cap:cap=proposed;binding=int(lead.id);queue_bound=queue_limited
		if queue_bound:network.queue_cap_samples=int(network.queue_cap_samples)+1
		if audit.has("enabled"):
			audit.plan[int(car.id)]={"original_cap":original,"selected_cap":cap,"binding_id":binding,"brake_estimate":brake_available(car)}
			if not network.is_empty():
				audit.plan[int(car.id)]["queue_bound"]=queue_bound
				audit.plan[int(car.id)]["preview_mm"]=preview
				audit.plan[int(car.id)]["lateral_step_mm"]=int(steps.get(int(car.id),0))
		if cap<original:
			car.traffic_speed_cap_mm_s=cap
			x.cap_samples=int(x.cap_samples)+1
			if cap<speed:x.brake_demands=int(x.brake_demands)+1

# External opt-in forensic telemetry. Never stored in state/checkpoints.
# Keep only current pre-tick / plan rows plus last pit-exit tick per actor.
static func forensic_row(car:Dictionary)->Dictionary:
	var d:Dictionary=car.dynamics
	var e:Dictionary=car.evolution
	return {"id":int(car.id),"name":str(car.name),"distance_mm":int(d.distance_mm),"lateral_mm":int(car.mega_30.lateral_mm),"speed_mm_s":int(d.speed_mm_s),"accel_mm_s2":int(d.dynamics_23.accel_mm_s2),"target_mm_s":int(d.dynamics_23.target_mm_s),"brake_limit_n":int(d.tyres_304.brake_limit_n),"brake_used_n":int(d.last_brake_n),"mass_kg":int(d.dry_mass_kg)+int(d.fuel_g)/1000,"tire":str(car.tire),"wear_micro":int(d.wear_micro),"lane":str(car.racecraft.lane),"phase":str(car.racecraft.phase),"target_id":int(car.racecraft.target_id),"pit_stage":str(car.pit_stage),"error_left":int(e.error_left),"error_kind":str(e.error_kind),"reaction_ticks":int(e.reaction_ticks),"neutral":bool(car.mega_30.neutral),"lap":int(car.laps_done),"finished":bool(car.finished),"progress_units":int(car.progress_units)}

static func begin_forensics(audit:Dictionary,roster:Array,control:int)->void:
	audit["before"]={};audit["plan"]={};audit["planned"]={};audit["control_before"]=control
	if not audit.has("last_exit"):audit["last_exit"]={}
	for car in roster:audit.before[int(car.id)]=forensic_row(car)

static func plan_forensics(audit:Dictionary,roster:Array,tick:int,water:int)->void:
	audit["water"]=water
	for car in roster:
		var id:int=int(car.id)
		audit.planned[id]=forensic_row(car)
		if str(audit.before[id].pit_stage)!="TRACK" and str(car.pit_stage)=="TRACK":
			audit.last_exit[id]=tick

static func record_crossing(audit:Dictionary,hit:Dictionary,a:int,b:int,before:Dictionary,after:Dictionary,lap:int,tick:int,already_active:bool)->void:
	# Keep each crossing sample, even in an existing overlap episode.
	var ar:Dictionary=audit.before.get(a,{})
	var br:Dictionary=audit.before.get(b,{})
	var ap:Dictionary=audit.planned.get(a,{})
	var bp:Dictionary=audit.planned.get(b,{})
	var ac:Dictionary=audit.plan.get(a,{})
	var bc:Dictionary=audit.plan.get(b,{})
	var rear:int=a if int(hit.start_long_mm)>0 else b
	var front:int=b if rear==a else a
	var rp:Dictionary=audit.planned.get(rear,{})
	var fp:Dictionary=audit.planned.get(front,{})
	var rc:Dictionary=audit.plan.get(rear,{})
	var tags:Array[String]=[]
	var age_a:int=tick-int(audit.last_exit.get(a,-1000000))
	var age_b:int=tick-int(audit.last_exit.get(b,-1000000))
	if mini(age_a,age_b)<=10:tags.append("recent_pit_exit")
	if int(audit.control_before)>0:tags.append("neutralized")
	if int(ar.get("error_left",0))>0 or int(br.get("error_left",0))>0 or int(ap.get("error_left",0))>0 or int(bp.get("error_left",0))>0:tags.append("driver_error_active")
	if int(after[a][1])!=int(before[a][1]) or int(after[b][1])!=int(before[b][1]):tags.append("lateral_motion")
	if absi(int(hit.start_long_mm))<=LENGTH_MM:tags.append("initial_longitudinal_overlap")
	if not rc.is_empty() and int(rc.selected_cap)<int(rp.speed_mm_s):tags.append("rear_brake_demand")
	if int(fp.get("accel_mm_s2",0))<0:tags.append("leader_prior_deceleration")
	if int(rc.get("binding_id",-1))==front:tags.append("pair_binding_cap")
	if absi(int(ar.get("distance_mm",0))-int(br.get("distance_mm",0)))>lap/2:tags.append("wrapped_lap_traffic")
	var row:Dictionary={"tick":tick,"a":a,"b":b,"rear":rear,"front":front,"hit":hit.duplicate(true),"already_active":already_active,"water":int(audit.water),"control_before":int(audit.control_before),"tags":tags,"a_before":ar,"b_before":br,"a_plan":ap,"b_plan":bp,"a_cap":ac,"b_cap":bc,"a_after_motion":after[a],"b_after_motion":after[b],"a_pit_exit_age":age_a,"b_pit_exit_age":age_b}
	audit["count"]=int(audit.get("count",0))+1
	if not audit.has("rows"):audit["rows"]=[]
	if audit.rows.size()<1024:audit.rows.append(row)
	else:audit["dropped"]=int(audit.get("dropped",0))+1

static func finish_forensics(audit:Dictionary,roster:Array,tick:int)->void:
	var rows:Array=audit.get("rows",[])
	for i in range(rows.size()-1,-1,-1):
		var row:Dictionary=rows[i]
		if int(row.tick)!=tick:break
		for car in roster:
			if int(car.id)==int(row.a):row["a_settled"]=forensic_row(car)
			elif int(car.id)==int(row.b):row["b_settled"]=forensic_row(car)
