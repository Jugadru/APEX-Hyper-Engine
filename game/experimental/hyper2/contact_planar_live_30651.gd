extends RefCounted
## E3B2C1: opt-in planar race adapter, bounded controlled TRACK ticks.
## Existing real longitudinal force preparation is authoritative. A
## separate lateral actuator tracks a bounded requested velocity using
## constant acceleration. Lateral work is never charged to V8/KERS.
const F=preload("res://experimental/hyper2/contact_planar_forced_30651.gd")
const C=preload("res://experimental/hyper2/contact_3065.gd")
const V=preload("res://experimental/apex2/vehicle_dynamics.gd")
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const Energy=preload("res://experimental/hyper2/energy_301.gd")
const Tyres=preload("res://experimental/hyper2/tyres_304.gd")
const KEY:="live_planar_30651"
const SCHEMA:=1
static func initial()->Dictionary:
	return {"schema":SCHEMA,"actors":{},"last":{},"impacts":0,"dissipated_j":0.0,"actuator_work_j":0.0}
static func number(v:Variant)->bool:
	return typeof(v)==TYPE_FLOAT and is_finite(float(v))
static func valid(s:Variant,roster:Array,tick:int)->bool:
	if not s is Dictionary or s.size() not in [6,7] or not s.has_all(initial().keys()) or (s.size()==7 and not s.has("maneuver_exchange")):return false
	if typeof(s.schema)!=TYPE_INT or s.schema!=SCHEMA or typeof(s.impacts)!=TYPE_INT or s.impacts<0 or not number(s.dissipated_j) or float(s.dissipated_j)< -0.000001 or not number(s.actuator_work_j):return false
	if not s.actors is Dictionary or not s.last is Dictionary:return false
	if s.actors.is_empty():return not s.has("maneuver_exchange") and s.last.is_empty() and s.impacts==0 and s.dissipated_j==0.0 and s.actuator_work_j==0.0
	if s.actors.size()!=roster.size() or s.last.get("tick",-1)!=tick or not s.last.get("actors") is Dictionary or s.last.actors.size()!=roster.size() or not s.last.get("events") is Array:return false
	for key in ["external_work_j","actuator_work_j","dissipated_j","energy_before_j","energy_after_j","momentum_x_before","momentum_x_after","momentum_y_before","momentum_y_after","external_ix","external_iy"]:
		if not number(s.last.get(key)):return false
	if absf(float(s.last.energy_before_j)+float(s.last.external_work_j)-float(s.last.energy_after_j)-float(s.last.dissipated_j))>0.00001:return false
	if absf(float(s.last.momentum_x_after)-float(s.last.momentum_x_before)-float(s.last.external_ix))>0.0001 or absf(float(s.last.momentum_y_after)-float(s.last.momentum_y_before)-float(s.last.external_iy))>0.0001:return false
	if int(s.impacts)<s.last.events.size() or float(s.dissipated_j)+0.000001<float(s.last.dissipated_j):return false
	# Old schema-1 checkpoints without boundary audit remain readable.
	# Newly emitted records certify source and boundary partition.
	var boundary_keys:Array=["free_work_j","boundary_work_j","boundary_ix_ns","wall_iy_ns","wall_impact_work_j","wall_reaction_work_j","free_ix","free_iy"]
	var lateral_audit:bool=s.last.has("lateral_limit_work_j") or s.last.has("lateral_limit_iy_ns") or s.last.has("lateral_limit_hits")
	if lateral_audit:
		if not number(s.last.get("lateral_limit_work_j")) or not number(s.last.get("lateral_limit_iy_ns")) or not s.last.get("lateral_limit_hits") is Array or float(s.last.lateral_limit_work_j)>0.000001:return false
	var new_audit:bool=false
	for key in boundary_keys:new_audit=new_audit or s.last.has(key)
	if new_audit:
		for key in boundary_keys:
			if not number(s.last.get(key)):return false
		if not s.last.get("boundary_hits") is Array:return false
		if float(s.last.boundary_work_j)>0.000001 or absf(float(s.last.wall_reaction_work_j))>0.00001:return false
		if absf(float(s.last.external_work_j)-float(s.last.free_work_j)-float(s.last.boundary_work_j)-float(s.last.wall_reaction_work_j)-float(s.last.get("lateral_limit_work_j",0.0)))>0.00001:return false
		if absf(float(s.last.external_ix)-float(s.last.free_ix)-float(s.last.boundary_ix_ns)*1000.0)>0.0001 or absf(float(s.last.external_iy)-float(s.last.free_iy)-(float(s.last.wall_iy_ns)+float(s.last.get("lateral_limit_iy_ns",0.0)))*1000.0)>0.0001:return false
		var sums:Array=[0.0,0.0,0.0,0.0,0.0]
		for report in s.last.actors.values():
			if not report is Dictionary:return false
			for key in ["boundary_work_j","boundary_ix_ns","wall_impact_iy_ns","wall_reaction_iy_ns","wall_impact_work_j","wall_reaction_work_j"]:
				if not number(report.get(key)):return false
			sums[0]+=float(report.boundary_work_j);sums[1]+=float(report.boundary_ix_ns)
			sums[2]+=float(report.wall_impact_iy_ns)+float(report.wall_reaction_iy_ns)
			sums[3]+=float(report.wall_impact_work_j);sums[4]+=float(report.wall_reaction_work_j)
		for i in range(5):
			var key:String=["boundary_work_j","boundary_ix_ns","wall_iy_ns","wall_impact_work_j","wall_reaction_work_j"][i]
			if absf(float(sums[i])-float(s.last[key]))>0.00001:return false
	if lateral_audit:
		if not new_audit:return false
		var work:float=0.0;var impulse:float=0.0
		for report in s.last.actors.values():
			if not report is Dictionary or not number(report.get("lateral_limit_work_j")) or not number(report.get("lateral_limit_iy_ns")) or float(report.lateral_limit_work_j)>0.000001:return false
			work+=float(report.lateral_limit_work_j);impulse+=float(report.lateral_limit_iy_ns)
		if absf(work-float(s.last.lateral_limit_work_j))>0.00001 or absf(impulse-float(s.last.lateral_limit_iy_ns))>0.000001:return false
	# E4C2 records are independently reconstructed from the committed
	# axle state and applied longitudinal force, not trusted telemetry.
	# Older schema-1 records without a grip certificate remain readable.
	var grip_audit:bool=s.last.has("grip_limited_actors") or s.last.has("maneuver_work_upper_j")
	var grip_count:int=0;var grip_upper:float=0.0;var grip_work:float=0.0
	if grip_audit:
		if not new_audit or not lateral_audit or typeof(s.last.get("grip_limited_actors"))!=TYPE_INT or not number(s.last.get("maneuver_work_upper_j")):return false
	var exchange_audit:bool=s.has("maneuver_exchange") or s.last.has("maneuver_input_j") or s.last.has("maneuver_removed_j")
	var supplied:float=0.0;var removed:float=0.0
	if exchange_audit:
		if not grip_audit or not number(s.last.get("maneuver_input_j")) or not number(s.last.get("maneuver_removed_j")):return false
		var exchange:Variant=s.get("maneuver_exchange")
		if not exchange is Dictionary or exchange.size()!=4 or not exchange.has_all(["first_tick","baseline_net_j","input_j","removed_j"]):return false
		if typeof(exchange.first_tick)!=TYPE_INT or int(exchange.first_tick)<1 or int(exchange.first_tick)>tick:return false
		for key in ["baseline_net_j","input_j","removed_j"]:
			if not number(exchange[key]):return false
		if float(exchange.input_j)<0.0 or float(exchange.removed_j)<0.0:return false
		if absf(float(exchange.baseline_net_j)+float(exchange.input_j)-float(exchange.removed_j)-float(s.actuator_work_j))>0.00001:return false
	for car in roster:
		var id:int=int(car.id)
		var x:Variant=s.actors.get(id)
		if not x is Dictionary or x.size()!=4 or not x.has_all(["position_fraction_mm","speed_fraction_mm_s","y_mm","vy_mm_s"]):return false
		for key in x:
			if not number(x[key]):return false
		if float(x.position_fraction_mm)<0.0 or float(x.position_fraction_mm)>=1.0 or float(x.speed_fraction_mm_s)<0.0 or float(x.speed_fraction_mm_s)>=1.0:return false
		if floori(float(x.position_fraction_mm)*1000.0)!=int(car.dynamics.distance_remainder) or float(car.dynamics.speed_mm_s)+float(x.speed_fraction_mm_s)>R.MAX_SPEED_MM_S:return false
		if absf(float(x.y_mm))>2200.0 or absf(float(x.vy_mm_s))>1400.0+F.VE or roundi(float(x.y_mm))!=int(car.mega_30.lateral_mm) or roundi(float(x.vy_mm_s))!=int(car.mega_30.lateral_velocity_mm_s):return false
		var report:Variant=s.last.actors.get(id)
		if not report is Dictionary or report.get("y_mm")!=x.y_mm or report.get("vy_mm_s")!=x.vy_mm_s:return false
		if new_audit and (typeof(report.get("governor_j"))!=TYPE_INT or int(report.governor_j)!=roundi(-float(report.boundary_work_j)) or int(car.dynamics.energy_301.get("governor_j",-1))!=int(report.governor_j)):return false
		if grip_audit:
			if not report.get("maneuver_budget") is Dictionary or not number(report.get("start_y_mm")) or not number(report.get("start_vy_mm_s")) or not number(report.get("lateral_goal_mm")) or not number(report.get("external_y_work_j")):return false
			var budget:Dictionary=report.maneuver_budget
			if not number(budget.get("requested_accel_mm_s2")) or typeof(budget.get("mass_kg"))!=TYPE_INT:return false
			var y:float=float(report.start_y_mm);var vy:float=float(report.start_vy_mm_s);var goal:float=float(report.lateral_goal_mm)
			if absf(y)>2200.0 or absf(vy)>1400.0+F.VE or goal not in [-2200.0,0.0,2200.0]:return false
			var requested:float=(clampf((goal-y)/F.DT,-1400.0,1400.0)-vy)/F.DT
			if absf(requested-float(budget.requested_accel_mm_s2))>0.000000001:return false
			var wheels:Dictionary=car.dynamics[Tyres.KEY]
			var drive:int=int(car.dynamics.energy_301.applied_n)
			var brake:int=int(wheels.applied_brake_n)
			var prepared:Dictionary={"mass_kg":int(budget.mass_kg),"wheel_state":wheels,"engine_n":drive,"brake_force":brake,"braking":brake>0}
			var rebuilt:Dictionary=Tyres.maneuver_budget(prepared,requested)
			if rebuilt.is_empty() or var_to_bytes(rebuilt)!=var_to_bytes(budget):return false
			if not Tyres.maneuver_work(rebuilt,float(x.y_mm)-y,float(report.external_y_work_j)):return false
			grip_count+=1 if bool(rebuilt.limited) else 0
			grip_upper+=float(rebuilt.work_upper_j);grip_work+=float(report.external_y_work_j)
			if exchange_audit:
				if not Tyres.maneuver_exchange(rebuilt,float(x.y_mm)-y,report):return false
				supplied+=float(report.lateral_input_j);removed+=float(report.lateral_removed_j)
	if grip_audit and (grip_count!=int(s.last.grip_limited_actors) or absf(grip_upper-float(s.last.maneuver_work_upper_j))>0.00001 or absf(grip_work-float(s.last.actuator_work_j))>0.00001):return false
	if exchange_audit:
		if absf(supplied-float(s.last.maneuver_input_j))>0.00001 or absf(removed-float(s.last.maneuver_removed_j))>0.00001:return false
		if absf(supplied-removed-float(s.last.actuator_work_j))>0.00001:return false
		var exchange:Dictionary=s.maneuver_exchange
		if float(exchange.input_j)+0.00001<supplied or float(exchange.removed_j)+0.00001<removed:return false
		if int(exchange.first_tick)==tick and (absf(float(exchange.input_j)-supplied)>0.00001 or absf(float(exchange.removed_j)-removed)>0.00001):return false
	if s.last.has("motion_schema") and not motion_valid(s.last):return false
	return true

## Read-only piecewise motion projection. Time is seconds within the
## last committed tick. Half-open segments choose the post-impulse
## velocity at an interior event; the final sample uses settled state.
## No interpolation across impulses, no extrapolation or visual repair.
static func sample_motion(h:Dictionary,id:int,t:float)->Dictionary:
	if not is_finite(t) or t<0.0 or t>F.DT or h.get("motion_schema")!=1 or not h.get("actors") is Dictionary or not h.actors.has(id) or not h.get("intervals") is Array or h.intervals.is_empty():return {}
	var a:Dictionary=h.actors[id]
	var first:Dictionary=h.intervals[0].motion[id]
	var absolute:float=float(a.start_distance_mm)+float(a.start_position_fraction_mm)
	if t==F.DT:
		return {"distance_mm":absolute+float(a.travel_mm),"y_mm":float(a.y_mm),"vx_mm_s":float(a.speed_mm_s),"vy_mm_s":float(a.vy_mm_s)}
	for segment in h.intervals:
		if t>=float(segment.start_s) and t<float(segment.end_s):
			var x:Dictionary=segment.motion[id];var dt:float=t-float(segment.start_s)
			return {"distance_mm":absolute+float(x.x_mm)-float(first.x_mm)+F.travel(float(x.vx_mm_s),float(x.ax_mm_s2),dt),"y_mm":float(x.y_mm)+F.travel(float(x.vy_mm_s),float(x.ay_mm_s2),dt),"vx_mm_s":float(x.vx_mm_s)+float(x.ax_mm_s2)*dt,"vy_mm_s":float(x.vy_mm_s)+float(x.ay_mm_s2)*dt}
	return {}

## Validate continuous position, per-event velocity jump from reported
## impulses, and the final settled trajectory. Trace is optional only
## for checkpoints from before E-V1; new ticks always emit it.
static func motion_valid(h:Dictionary)->bool:
	if h.get("motion_schema")!=1 or not h.get("actors") is Dictionary or not h.get("intervals") is Array or h.intervals.is_empty() or not h.get("events") is Array:return false
	var last_t:float=-1.0
	for e in h.events:
		if not e is Dictionary or not number(e.get("time_s")) or float(e.time_s)<0.0 or float(e.time_s)>F.DT or float(e.time_s)<last_t or not e.get("impulses") is Array:return false
		last_t=float(e.time_s)
	var elapsed:float=0.0
	for segment in h.intervals:
		if not segment is Dictionary or not number(segment.get("start_s")) or not number(segment.get("end_s")) or float(segment.start_s)!=elapsed or float(segment.end_s)<=elapsed or float(segment.end_s)>F.DT or not segment.get("motion") is Dictionary or segment.motion.size()!=h.actors.size():return false
		elapsed=float(segment.end_s)
	if elapsed!=F.DT:return false
	for id in h.actors:
		var a:Dictionary=h.actors[id]
		for key in ["start_position_fraction_mm","start_speed_mm_s","start_y_mm","start_vy_mm_s","travel_mm","y_mm","vy_mm_s","speed_mm_s"]:
			if not number(a.get(key)):return false
		if float(a.start_position_fraction_mm)<0.0 or float(a.start_position_fraction_mm)>=1.0 or typeof(a.get("start_distance_mm"))!=TYPE_INT or not a.get("maneuver_budget") is Dictionary:return false
		var mass:int=int(a.maneuver_budget.get("mass_kg",0))
		if mass<=0:return false
		var first:Variant=h.intervals[0].motion.get(id)
		if not first is Dictionary or not number(first.get("x_mm")):return false
		var px:float=float(first.x_mm);var py:float=float(a.start_y_mm)
		var vx:float=float(a.start_speed_mm_s);var vy:float=float(a.start_vy_mm_s)
		var event_index:int=0
		for segment in h.intervals:
			var x:Variant=segment.motion.get(id)
			if not x is Dictionary:return false
			for key in ["x_mm","y_mm","vx_mm_s","vy_mm_s","ax_mm_s2","ay_mm_s2"]:
				if not number(x.get(key)):return false
			while event_index<h.events.size() and absf(float(h.events[event_index].time_s)-float(segment.start_s))<=F.TE:
				var jump:Dictionary=motion_jump(h.events[event_index],int(id),mass)
				if jump.is_empty():return false
				vx+=float(jump.x);vy+=float(jump.y);event_index+=1
			if event_index<h.events.size() and float(h.events[event_index].time_s)<float(segment.end_s)-F.TE:return false
			if absf(float(x.x_mm)-px)>F.GE or absf(float(x.y_mm)-py)>F.GE or absf(float(x.vx_mm_s)-vx)>F.VE or absf(float(x.vy_mm_s)-vy)>F.VE:return false
			var dt:float=float(segment.end_s)-float(segment.start_s)
			px=float(x.x_mm)+F.travel(float(x.vx_mm_s),float(x.ax_mm_s2),dt)
			py=float(x.y_mm)+F.travel(float(x.vy_mm_s),float(x.ay_mm_s2),dt)
			vx=float(x.vx_mm_s)+float(x.ax_mm_s2)*dt
			vy=float(x.vy_mm_s)+float(x.ay_mm_s2)*dt
		while event_index<h.events.size() and absf(float(h.events[event_index].time_s)-F.DT)<=F.TE:
			var jump:Dictionary=motion_jump(h.events[event_index],int(id),mass)
			if jump.is_empty():return false
			vx+=float(jump.x);vy+=float(jump.y);event_index+=1
		if event_index!=h.events.size() or absf(px-float(first.x_mm)-float(a.travel_mm))>F.GE or absf(py-float(a.y_mm))>F.GE or absf(vx-float(a.speed_mm_s))>F.VE or absf(vy-float(a.vy_mm_s))>F.VE:return false
	return true

static func motion_jump(event:Dictionary,id:int,mass:int)->Dictionary:
	var dx:float=0.0;var dy:float=0.0
	for e in event.impulses:
		if not e is Dictionary or not e.has_all(["a_id","b_id","axis","normal","impulse_ns"]) or not number(e.impulse_ns) or not number(e.normal) or float(e.impulse_ns)<0.0 or absf(float(e.normal))!=1.0 or str(e.axis) not in ["vx_mm_s","vy_mm_s"]:return {}
		var sign_value:float=-1.0 if int(e.a_id)==id else (1.0 if int(e.b_id)==id else 0.0)
		var dv:float=sign_value*float(e.normal)*float(e.impulse_ns)*1000.0/mass
		if e.axis=="vx_mm_s":dx+=dv
		else:dy+=dv
	for wall in event.get("wall_impulses",[]):
		if not wall is Dictionary or not wall.has_all(["id","impulse_ns"]) or not number(wall.impulse_ns):return {}
		if int(wall.id)==id:dy+=float(wall.impulse_ns)*1000.0/mass
	return {"x":dx,"y":dy}

static func fail(status:String)->Dictionary:
	return {"status":status}
## Inelastic face projections are mass-weighted averages, so no
## longitudinal impact can exceed the fastest pre-impact speed. Sustained
## unilateral reactions also average free accelerations over active pools.
## Thus max(v0)+max(0,a_free)*t bounds every forward velocity. Reducing
## drive cannot increase this bound. Round upwards before source limiting.
static func travel_upper(rows:Array)->int:
	var vmax:float=0.0;var amax:float=0.0
	for row in rows:
		vmax=maxf(vmax,float(row.vx_mm_s))
		amax=maxf(amax,float(row.free_ax_mm_s2))
	return maxi(1,ceili(minf(R.MAX_SPEED_MM_S*F.DT,vmax*F.DT+0.5*amax*F.DT*F.DT))+1)

## Keep target and source limits independent; never alter a braking
## command to fund a collision. The existing wheel ledger remains final
## authority and rejects any settlement that violates either budget.
static func budget_force_plan(plan:Dictionary,upper:int)->Dictionary:
	if upper<1 or upper>C.MAX_STEP_MM or int(plan.mass_kg)<=0 or int(plan.engine_n)<0 or int(plan.share)<0 or int(plan.share)>1000 or int(plan.v8_budget)<0 or int(plan.kers_budget)<0:return {}
	var out:Dictionary=plan.duplicate(true)
	out.contact_budget_upper_mm=upper
	out.contact_budget_limited=false
	if bool(plan.braking):return out
	var drive:int=Energy.limit(int(plan.engine_n),int(plan.share),int(plan.v8_budget),int(plan.kers_budget),upper)
	if drive<int(plan.engine_n):
		out.contact_budget_limited=true
		out.contact_power_limited=true
		out.engine_n=drive
		out.force_n=drive-int(plan.drag_n)-int(plan.rolling_n)
		out.acceleration_mm_s2=int(int(out.force_n)*1000/int(plan.mass_kg))
	return out

## Preserve the physical force at a hard domain endpoint. A tactical
## target is still prepared by the existing drive limiter. Only the
## actual zero/max domain is permitted to defer to event integration.
static func bounded_force_plan(plan:Dictionary,vx:float)->Dictionary:
	var hard:bool=(int(plan.next_speed)==0 and int(plan.unclamped_speed)<0) or (int(plan.next_speed)==R.MAX_SPEED_MM_S and int(plan.unclamped_speed)>R.MAX_SPEED_MM_S)
	var out:Dictionary={}
	if hard:
		if not bool(plan.settle_energy) or not bool(plan.advanced) or int(plan.step_ms)!=V.STEP_MS or not is_finite(vx) or vx<0.0 or vx>R.MAX_SPEED_MM_S:return {}
		out=plan.duplicate(true)
		out.contact_domain_limited=true
	else:
		out=V.contact_force_plan(plan,vx).duplicate(true)
	if out.is_empty():return {}
	out.contact_boundaries=true
	return out

static func solve(entries:Array,s:Dictionary,lap:int,tick:int)->Dictionary:
	if entries.size()<2 or entries.size()>24 or lap<1000000 or lap>30000000:return fail("UNSUPPORTED_PLANAR_ROSTER")
	if not s.actors.is_empty() and s.actors.size()!=entries.size():return fail("UNSUPPORTED_PLANAR_ROSTER_CHANGE")
	var ordered:Array=[];var by_id:Dictionary={}
	for entry in entries:
		var id:int=int(entry.id)
		if by_id.has(id) or int(entry.distance_mm)<=0:return fail("INVALID_PLANAR_ACTOR")
		var e:Dictionary=entry.duplicate();e.track_mm=posmod(int(entry.distance_mm),lap)
		ordered.append(e);by_id[id]=e
	ordered.sort_custom(func(a:Dictionary,b:Dictionary)->bool:return int(a.id)<int(b.id) if int(a.track_mm)==int(b.track_mm) else int(a.track_mm)<int(b.track_mm))
	var cut:int=0;var largest:int=-1
	for i in range(ordered.size()):
		var j:int=(i+1)%ordered.size()
		var gap:int=int(ordered[j].track_mm)-int(ordered[i].track_mm)+(lap if j==0 else 0)
		if gap>largest:largest=gap;cut=j
	if largest<=C.LENGTH_MM+C.MAX_STEP_MM+2:return fail("UNSUPPORTED_PLANAR_CYCLIC_COMPONENT")
	var origin:int=int(ordered[cut].track_mm)
	var rows:Array=[];var effective:Dictionary={};var starts:Dictionary={};var requests:Dictionary={};var grip_budgets:Dictionary={}
	for e in ordered:
		var id:int=int(e.id)
		if not s.actors.is_empty() and not s.actors.has(id):return fail("UNSUPPORTED_PLANAR_ROSTER_CHANGE")
		var saved:Dictionary=s.actors.get(id,{})
		var x:float=posmod(int(e.track_mm)-origin,lap)+float(saved.get("position_fraction_mm",float(e.distance_remainder)/1000.0))
		var vx:float=float(e.speed_mm_s)+float(saved.get("speed_fraction_mm_s",0.0))
		var y:float=float(saved.get("y_mm",float(e.lateral_mm)))
		var vy:float=float(saved.get("vy_mm_s",float(e.lateral_velocity_mm_s)))
		var plan:Dictionary=bounded_force_plan(e.plan,vx)
		if plan.is_empty():return fail("UNSUPPORTED_PLANAR_SPEED_CAP")
		var goal:float=float(e.lateral_goal_mm)
		var desired:float=clampf((goal-y)/F.DT,-1400.0,1400.0)
		# Actuator acceleration is sampled before impact, not chosen
		# from the resulting position. Work is reported signed.
		var ay:float=(desired-vy)/F.DT
		var row:Dictionary={"id":id,"mass_kg":int(plan.mass_kg),"x_mm":x,"y_mm":y,"vx_mm_s":vx,"vy_mm_s":vy,"free_ax_mm_s2":int(plan.acceleration_mm_s2),"free_ay_mm_s2":ay}
		rows.append(row);starts[id]=row.duplicate(true);effective[id]=plan
		requests[id]={"accel":ay,"goal":goal}
	var upper:int=travel_upper(rows)
	for row in rows:
		var id:int=int(row.id)
		var plan:Dictionary=budget_force_plan(effective[id],upper)
		if plan.is_empty():return fail("INVALID_PLANAR_SOURCE_BUDGET")
		effective[id]=plan
		row.free_ax_mm_s2=int(plan.acceleration_mm_s2)
		starts[id].free_ax_mm_s2=row.free_ax_mm_s2
		# Reserve cornering demand and use the *final* source-limited
		# longitudinal force. Do not modify braking or apply lateral
		# force after integrating the trajectory.
		var grip:Dictionary=Tyres.maneuver_budget(plan,float(requests[id].accel))
		if grip.is_empty():return fail("INVALID_PLANAR_TYRE_BUDGET")
		grip_budgets[id]=grip
		row.free_ay_mm_s2=float(grip.accel_mm_s2)
		starts[id].free_ay_mm_s2=row.free_ay_mm_s2
	var report:Dictionary=F.step(rows,not s.actors.is_empty(),true,true,true,true)
	if report.status not in ["CONTACT","NO_CONTACT"]:return fail(str(report.status))
	var next:Dictionary={};var settled:Dictionary={};var history_actors:Dictionary={};var actuator:float=0.0
	var grip_count:int=0;var grip_upper:float=0.0
	var supplied:float=0.0;var removed:float=0.0
	for row in report.actors:
		var id:int=int(row.id);var start:Dictionary=starts[id];var entry:Dictionary=by_id[id];var plan:Dictionary=effective[id];var ledger:Dictionary=report.ledger[id]
		if float(ledger.min_y_mm)< -2200.0-F.GE or float(ledger.max_y_mm)>2200.0+F.GE or absf(float(row.y_mm))>2200.0:return fail("UNRESOLVED_LATERAL_TRACK_BOUNDARY")
		var travel:float=float(row.x_mm)-float(start.x_mm)
		var relative:float=float(row.x_mm)-float(posmod(int(entry.track_mm)-origin,lap))
		var whole:int=floori(relative);var xf:float=relative-whole
		var vx:float=float(row.vx_mm_s);var vf:float=vx-floori(vx)
		var rounding:float=float(ledger.external_x_work_j)-int(plan.force_n)*travel/1000.0
		if travel<0.0 or travel>upper or whole<0 or absf(rounding)>int(plan.mass_kg)*travel/1000000.0+0.000001:return fail("PLANAR_FORCE_ROUNDING_FAILURE")
		var result:Dictionary={"start_speed_mm_s":float(start.vx_mm_s),"start_distance_mm":int(entry.distance_mm),"travel_mm":travel,"speed_mm_s":vx,"distance_delta_mm":whole,"distance_remainder":floori(xf*1000.0),"accel_mm_s2":float(row.ax_mm_s2),"contact_work_j":float(ledger.contact_x_work_j),"boundary_work_j":float(ledger.boundary_work_j),"force_rounding_work_j":rounding,"y_mm":float(row.y_mm),"vy_mm_s":float(row.vy_mm_s)}
		var grip:Dictionary=grip_budgets[id]
		if not Tyres.maneuver_exchange(grip,float(row.y_mm)-float(start.y_mm),ledger):return fail("PLANAR_TYRE_WORK_FAILURE")
		supplied+=float(ledger.lateral_input_j);removed+=float(ledger.lateral_removed_j)
		if V.contact_energy(plan,result).is_empty():return fail("UNSUPPORTED_PLANAR_WHEEL_WORK_BUDGET")
		next[id]={"position_fraction_mm":xf,"speed_fraction_mm_s":vf,"y_mm":float(row.y_mm),"vy_mm_s":float(row.vy_mm_s)}
		settled[id]={"plan":plan,"result":result}
		var audit:Dictionary=result.duplicate(true);audit.merge(ledger)
		audit.maneuver_budget=grip.duplicate(true);audit.start_y_mm=float(start.y_mm);audit.start_vy_mm_s=float(start.vy_mm_s);audit.lateral_goal_mm=float(requests[id].goal)
		audit.start_position_fraction_mm=float(s.actors.get(id,{}).get("position_fraction_mm",float(entry.distance_remainder)/1000.0))
		grip_count+=1 if bool(grip.limited) else 0
		grip_upper+=float(grip.work_upper_j)
		audit.governor_j=roundi(-float(ledger.boundary_work_j))
		audit.budget_upper_mm=upper;audit.budget_limited=bool(plan.contact_budget_limited);audit.drive_n=0 if bool(plan.braking) else int(plan.engine_n)
		audit.v8_exact_j=float(audit.drive_n)*travel*(1000-int(plan.share))/1000000.0
		audit.kers_exact_j=float(audit.drive_n)*travel*int(plan.share)/1000000.0
		audit.v8_budget_j=int(plan.v8_budget);audit.kers_budget_j=int(plan.kers_budget)
		history_actors[id]=audit
		actuator+=float(ledger.external_y_work_j)
	var history:Dictionary={"tick":tick,"motion_schema":1,"status":str(report.status),"events":report.events,"intervals":report.intervals,"actors":history_actors,"external_work_j":float(report.external_work_j)+float(report.boundary_work_j)+float(report.wall_reaction_work_j)+float(report.lateral_limit_work_j),"free_work_j":float(report.external_work_j),"boundary_work_j":float(report.boundary_work_j),"boundary_ix_ns":float(report.boundary_ix_ns),"boundary_hits":report.boundary_hits,"wall_iy_ns":float(report.wall_iy_ns),"wall_impact_work_j":float(report.wall_impact_work_j),"wall_reaction_work_j":float(report.wall_reaction_work_j),"lateral_limit_work_j":float(report.lateral_limit_work_j),"lateral_limit_iy_ns":float(report.lateral_limit_iy_ns),"lateral_limit_hits":report.lateral_limit_hits,"actuator_work_j":actuator,"grip_limited_actors":grip_count,"maneuver_work_upper_j":grip_upper,"maneuver_input_j":supplied,"maneuver_removed_j":removed,"dissipated_j":float(report.dissipated_j),"energy_before_j":float(report.initial.energy),"energy_after_j":float(report.final.energy),"momentum_x_before":float(report.initial.px),"momentum_x_after":float(report.final.px),"momentum_y_before":float(report.initial.py),"momentum_y_after":float(report.final.py),"external_ix":float(report.external_ix_kg_mm_s)+float(report.boundary_ix_ns)*1000.0,"external_iy":float(report.external_iy_kg_mm_s)+(float(report.wall_iy_ns)+float(report.lateral_limit_iy_ns))*1000.0,"free_ix":float(report.external_ix_kg_mm_s),"free_iy":float(report.external_iy_kg_mm_s)}
	if not motion_valid(history):return fail("PLANAR_MOTION_TRACE_FAILURE")
	var updated:Dictionary={"schema":SCHEMA,"actors":next,"last":history,"impacts":int(s.impacts)+report.events.size(),"dissipated_j":float(s.dissipated_j)+float(report.dissipated_j),"actuator_work_j":float(s.actuator_work_j)+actuator}
	# Preserve earlier signed work as a migration baseline. Gross
	# exchange before the first certified tick is unknown, not invented.
	var exchange:Dictionary=s.get("maneuver_exchange",{"first_tick":tick,"baseline_net_j":float(s.actuator_work_j),"input_j":0.0,"removed_j":0.0}).duplicate(true)
	exchange.input_j+=supplied;exchange.removed_j+=removed
	if absf(supplied-removed-actuator)>0.00001 or absf(float(exchange.baseline_net_j)+float(exchange.input_j)-float(exchange.removed_j)-float(updated.actuator_work_j))>0.00001:return fail("PLANAR_GROSS_WORK_FAILURE")
	updated.maneuver_exchange=exchange
	return {"status":"PASS","settled":settled,"state":updated}
