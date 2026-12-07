extends RefCounted
## E3B1: longitudinal coordinator on independently swept lateral corridors.
## Physical cyclic order is independent of absolute sporting lap distance.
const F=preload("res://experimental/hyper2/contact_forced_30651.gd")
const C=preload("res://experimental/hyper2/contact_3065.gd")
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const V=preload("res://experimental/apex2/vehicle_dynamics.gd")
const T=preload("res://experimental/hyper2/contact_toi_30651.gd")
const KEY:="live_contact_30651"
const SCHEMA:=1

static func initial()->Dictionary:
	return {"schema":SCHEMA,"actors":{},"last":{},"impacts":0,"dissipated_j":0.0}

static func valid(s:Variant,roster:Array,tick:int)->bool:
	if not s is Dictionary or s.size()!=5 or not s.has_all(initial().keys()):return false
	if typeof(s.schema)!=TYPE_INT or s.schema!=SCHEMA or typeof(s.impacts)!=TYPE_INT or s.impacts<0 or typeof(s.dissipated_j)!=TYPE_FLOAT or not is_finite(s.dissipated_j) or s.dissipated_j<0.0:return false
	if not s.actors is Dictionary or not s.last is Dictionary:return false
	if s.actors.is_empty():return s.last.is_empty() and s.impacts==0 and s.dissipated_j==0.0
	if s.last.get("tick",-1)!=tick or not s.last.get("actors") is Dictionary or not s.last.get("events") is Array or s.actors.size()!=s.last.actors.size():return false
	var count:int=0
	for car in roster:
		var id:int=int(car.id)
		if not s.actors.has(id):continue
		var x:Variant=s.actors[id]
		if not x is Dictionary or x.size()!=2 or not x.has_all(["position_fraction_mm","speed_fraction_mm_s"]):return false
		for key in x:
			if typeof(x[key])!=TYPE_FLOAT or not is_finite(x[key]) or float(x[key])<0.0 or float(x[key])>=1.0:return false
		if floori(float(x.position_fraction_mm)*1000.0)!=int(car.dynamics.distance_remainder):return false
		if float(car.dynamics.speed_mm_s)+float(x.speed_fraction_mm_s)>R.MAX_SPEED_MM_S:return false
		if not s.last.actors.has(id):return false
		count+=1
	return count==s.actors.size()

static func fail(reason:String)->Dictionary:
	return {"status":reason}

## Conservative swept-pair certificate. The existing lane integrator moves
## linearly over the tick; longitudinal travel is nonnegative and <= MAX_STEP.
## A two-axis contact is impossible if either axis is separated for the tick.
static func independent_pair(a:Dictionary,b:Dictionary,lap:int)->bool:
	var forward:int=posmod(int(b.distance_mm)-int(a.distance_mm),lap)
	var longitudinal:int=mini(forward,lap-forward)
	if longitudinal>C.LENGTH_MM+C.MAX_STEP_MM+2:return true
	var start:int=int(b.lateral_mm)-int(a.lateral_mm)
	var finish:int=start+int(b.lateral_step_mm)-int(a.lateral_step_mm)
	return mini(start,finish)>C.WIDTH_MM or maxi(start,finish)<-C.WIDTH_MM

## The prepared plans are those produced by the real race wrappers after
## commands and driver decisions. No actor or plan is modified here.
static func solve(entries:Array,persistent:Dictionary,lap:int,tick:int)->Dictionary:
	if entries.size()<1 or entries.size()>24 or lap<1000000 or lap>30000000:return fail("UNSUPPORTED_ROSTER")
	var groups:Dictionary={};var seen:Dictionary={}
	for entry in entries:
		var id:int=int(entry.id);var lane:int=int(entry.lateral_mm)
		if seen.has(id):return fail("INVALID_ACTOR")
		seen[id]=true
		var step:int=int(entry.lateral_step_mm)
		if absi(lane)>2200 or absi(step)>280 or absi(lane+step)>2200:return fail("INVALID_LATERAL_PATH")
		if int(entry.distance_mm)<=0:return fail("UNSUPPORTED_ROUTE_BOUNDARY")
		var key:Vector2i=Vector2i(lane,step)
		if not groups.has(key):groups[key]=[]
		groups[key].append(entry)
	for id in persistent.actors:
		if not seen.has(id):return fail("UNSUPPORTED_ROSTER_CHANGE")
	var lanes:Array=groups.keys()
	lanes.sort_custom(func(a:Vector2i,b:Vector2i)->bool:return a.y<b.y if a.x==b.x else a.x<b.x)
	# Groups can translate laterally together. Distinct swept paths may
	# only be integrated independently with a conservative separation proof.
	for i in range(lanes.size()):
		for j in range(i+1,lanes.size()):
			for a in groups[lanes[i]]:
				for b in groups[lanes[j]]:
					if not independent_pair(a,b,lap):return fail("UNSUPPORTED_LATERAL_GEOMETRY")
	var combined:Dictionary={"tick":tick,"status":"NO_CONTACT","events":[],"actors":{},"external_work_j":0.0,"dissipated_j":0.0,"momentum_before_kg_mm_s":0.0,"momentum_after_kg_mm_s":0.0,"external_impulse_kg_mm_s":0.0,"energy_before_j":0.0,"energy_after_j":0.0}
	var next:Dictionary={};var settled:Dictionary={}
	for lane in lanes:
		var saved:Dictionary={"actors":{}}
		for entry in groups[lane]:
			if persistent.actors.has(entry.id):saved.actors[entry.id]=persistent.actors[entry.id]
		if groups[lane].size()==1 and saved.actors.is_empty():continue
		var result:Dictionary=solve_corridor(groups[lane],saved,lap,tick)
		if result.status=="FREE":continue
		if result.status!="PASS":return result
		next.merge(result.actors);settled.merge(result.settled)
		var h:Dictionary=result.history
		if h.status=="CONTACT":combined.status="CONTACT"
		for event in h.events:
			var tagged:Dictionary=event.duplicate(true);tagged.lateral_mm=lane.x
			tagged.lateral_step_mm=lane.y
			tagged.lateral_at_contact_mm=float(lane.x)+float(lane.y)*float(event.time_s)/F.DT
			combined.events.append(tagged)
		combined.actors.merge(h.actors)
		for key in ["external_work_j","dissipated_j","momentum_before_kg_mm_s","momentum_after_kg_mm_s","external_impulse_kg_mm_s","energy_before_j","energy_after_j"]:combined[key]+=float(h[key])
	if next.is_empty():return {"status":"FREE"}
	combined.events.sort_custom(func(a:Dictionary,b:Dictionary)->bool:
		if float(a.time_s)!=float(b.time_s):return float(a.time_s)<float(b.time_s)
		if int(a.lateral_mm)!=int(b.lateral_mm):return int(a.lateral_mm)<int(b.lateral_mm)
		return int(a.lateral_step_mm)<int(b.lateral_step_mm))
	if absf(float(combined.momentum_after_kg_mm_s)-float(combined.momentum_before_kg_mm_s)-float(combined.external_impulse_kg_mm_s))>0.0001:return fail("FIELD_MOMENTUM_FAILURE")
	if absf(float(combined.energy_before_j)+float(combined.external_work_j)-float(combined.energy_after_j)-float(combined.dissipated_j))>0.00001:return fail("FIELD_ENERGY_FAILURE")
	var updated:Dictionary={"schema":SCHEMA,"actors":next,"last":combined,"impacts":int(persistent.impacts)+combined.events.size(),"dissipated_j":float(persistent.dissipated_j)+float(combined.dissipated_j)}
	return {"status":"PASS","settled":settled,"state":updated}

static func solve_corridor(entries:Array,persistent:Dictionary,lap:int,tick:int)->Dictionary:
	if entries.is_empty():return fail("UNSUPPORTED_ROSTER")
	# Cut the circular lane at its largest empty arc. The omitted edge
	# cannot close within a tick if the free arc exceeds the maximum travel.
	var sorted:Array=[]
	for entry in entries:
		var row:Dictionary=entry.duplicate()
		row.track_mm=posmod(int(entry.distance_mm),lap)
		sorted.append(row)
	sorted.sort_custom(func(a:Dictionary,b:Dictionary)->bool:return int(a.track_mm)<int(b.track_mm) if int(a.track_mm)!=int(b.track_mm) else int(a.id)<int(b.id))
	var largest:int=-1;var cut:int=0
	for i in range(sorted.size()):
		var j:int=(i+1)%sorted.size()
		var gap:int=int(sorted[j].track_mm)-int(sorted[i].track_mm)+(lap if j==0 else 0)
		if gap>largest:largest=gap;cut=j
	if largest<=C.LENGTH_MM+C.MAX_STEP_MM+2:return fail("UNSUPPORTED_CYCLIC_COMPONENT")
	var ordered:Array=[]
	var origin:int=int(sorted[cut].track_mm)
	for i in range(sorted.size()):
		var e:Dictionary=sorted[(cut+i)%sorted.size()]
		e.local_mm=posmod(int(e.track_mm)-origin,lap)
		ordered.append(e)
	sorted=ordered
	var lane:int=int(sorted[0].lateral_mm)
	var lane_step:int=int(sorted[0].lateral_step_mm)
	var rows:Array=[];var ledger:Dictionary={};var by_id:Dictionary={}
	var need:bool=not persistent.actors.is_empty()
	var previous:float=-INF
	for entry in sorted:
		var id:int=int(entry.id);var plan:Dictionary=entry.plan
		if int(entry.lateral_mm)!=lane or int(entry.lateral_step_mm)!=lane_step:return fail("UNSUPPORTED_LATERAL_MOTION")
		if by_id.has(id) or int(plan.mass_kg)<R.MIN_MASS_KG or int(plan.mass_kg)>R.MAX_MASS_KG:return fail("INVALID_ACTOR")
		var saved:Dictionary=persistent.actors.get(id,{})
		var fraction:float=float(saved.get("position_fraction_mm",float(entry.distance_remainder)/1000.0))
		var speed:float=float(entry.speed_mm_s)+float(saved.get("speed_fraction_mm_s",0.0))
		var pos:float=float(entry.local_mm)+fraction
		if pos-previous<C.LENGTH_MM-F.GE:return fail("INITIAL_PENETRATION")
		if pos-previous<=C.LENGTH_MM+C.MAX_STEP_MM+1:need=true
		previous=pos
		by_id[id]=entry
		rows.append({"id":id,"mass_kg":int(plan.mass_kg),"position_mm":pos,"speed_mm_s":speed,"free_accel_mm_s2":int(plan.acceleration_mm_s2)})
		ledger[id]={"start_speed_mm_s":speed,"start_distance_mm":int(entry.distance_mm),"start_position_mm":pos,"external_work_j":0.0,"contact_work_j":0.0,"contact_impulse_ns":0.0,"lateral_start_mm":lane,"lateral_step_mm":lane_step}
	if not need:return {"status":"FREE"}
	var effective:Dictionary={}
	for row in rows:
		var plan:Dictionary=V.contact_force_plan(by_id[row.id].plan,float(row.speed_mm_s))
		if plan.is_empty():return fail("UNSUPPORTED_SPEED_CAP")
		if absi(int(plan.acceleration_mm_s2))>T.MAX_ACCEL:return fail("UNSUPPORTED_ACCELERATION")
		effective[int(row.id)]=plan
		row.free_accel_mm_s2=int(plan.acceleration_mm_s2)
		ledger[row.id]["target_limited"]=bool(plan.get("contact_target_limited",false))
		ledger[row.id]["drive_n"]=int(plan.engine_n)
		ledger[row.id]["free_accel_mm_s2"]=int(row.free_accel_mm_s2)
		ledger[row.id]["target_speed_mm_s"]=int(plan.next_speed)
	var report:Dictionary=F.integrate_local(rows,origin,0,Callable(),true,true)
	if report.status not in ["CONTACT","NO_CONTACT"]:return fail(str(report.status))
	if report.status=="NO_CONTACT" and persistent.actors.is_empty():return {"status":"FREE"}
	for interval in report.intervals:
		for a in interval.actor_work:
			var x:Dictionary=ledger[a.id]
			x.external_work_j+=float(a.external_work_j);x.contact_work_j+=float(a.contact_work_j);x.contact_impulse_ns+=float(a.contact_impulse_ns)
	for event in report.events:
		for pool in event.pools:
			for member in pool.members:
				var x:Dictionary=ledger[member.id]
				var u:float=float(member.before_mm_s);var v:float=float(member.after_mm_s);var m:int=int(member.mass_kg)
				x.contact_impulse_ns+=m*(v-u)/1000.0
				x.contact_work_j+=m*(v*v-u*u)/2000000.0
	var next:Dictionary={};var settled:Dictionary={}
	var sum_work:float=0.0;var sum_impulse:float=0.0
	for row in report.actors:
		var id:int=int(row.id);var x:Dictionary=ledger[id];var entry:Dictionary=by_id[id];var plan:Dictionary=effective[id]
		var local:float=float(row.position_mm)
		var relative:float=local-float(entry.local_mm)
		var whole:int=floori(relative);var fraction:float=relative-whole
		var speed:float=float(row.speed_mm_s);var speed_fraction:float=speed-floori(speed)
		var travel:float=float(row.travel_mm);var mass:int=int(row.mass_kg)
		var delta_ke:float=mass*(speed*speed-float(x.start_speed_mm_s)*float(x.start_speed_mm_s))/2000000.0
		var force_rounding:float=float(x.external_work_j)-int(plan.force_n)*travel/1000.0
		var impulse_error:float=mass*(speed-float(x.start_speed_mm_s)-float(row.free_accel_mm_s2)*F.DT)/1000.0-float(x.contact_impulse_ns)
		if absf(delta_ke-float(x.external_work_j)-float(x.contact_work_j))>0.00001 or absf(impulse_error)>0.000001:return fail("ACTOR_BALANCE_FAILURE")
		if absf(force_rounding)>mass*travel/1000000.0+0.000001:return fail("FORCE_ROUNDING_FAILURE")
		x.travel_mm=travel;x.speed_mm_s=speed;x.accel_mm_s2=float(row.accel_mm_s2);x.distance_delta_mm=whole;x.distance_remainder=floori(fraction*1000.0);x.force_rounding_work_j=force_rounding;x.delta_ke_j=delta_ke
		if int(x.distance_delta_mm)<0 or V.contact_energy(plan,x).is_empty():return fail("UNSUPPORTED_WHEEL_WORK_BUDGET")
		next[id]={"position_fraction_mm":fraction,"speed_fraction_mm_s":speed_fraction}
		settled[id]={"plan":plan,"result":x}
		sum_work+=float(x.contact_work_j);sum_impulse+=float(x.contact_impulse_ns)
	if absf(sum_work+float(report.dissipated_j))>0.00001 or absf(sum_impulse)>0.000001:return fail("CONTACT_BALANCE_FAILURE")
	var history:Dictionary={"tick":tick,"status":str(report.status),"events":report.events,"actors":ledger,"external_work_j":float(report.external_work_j),"dissipated_j":float(report.dissipated_j),"momentum_before_kg_mm_s":float(report.momentum_before_kg_mm_s),"momentum_after_kg_mm_s":float(report.momentum_after_kg_mm_s),"external_impulse_kg_mm_s":float(report.external_impulse_kg_mm_s),"energy_before_j":float(report.energy_before_j),"energy_after_j":float(report.energy_after_j)}
	return {"status":"PASS","settled":settled,"actors":next,"history":history}
