extends RefCounted
## D2A: accelerated longitudinal contact oracle. Perfectly inelastic
## simultaneous impacts and unilateral sustained compressive reactions.
## Prescribed constant external forces; no live kernel mutation.
const M=preload("res://experimental/hyper2/contact_multi_30651.gd")
const T=preload("res://experimental/hyper2/contact_toi_30651.gd")
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const C=preload("res://experimental/hyper2/contact_3065.gd")
const DT:=0.2
const GE:=0.000001
const VE:=0.000001
const TE:=0.000000000001
const MAX_EVENTS:=276

# Project free accelerations only across touching, equal-speed components.
# Prefix reaction = sum(m*(free_a-actual_a)); positive is compression.
# No tensile force can hold a separating pair together.
static func forces(rows:Array)->Dictionary:
	var reactions:Array=[];var i:int=0
	for row in rows:row["accel_mm_s2"]=float(row.free_accel_mm_s2)
	while i<rows.size()-1:
		if M.gap(rows,i)>GE or absf(float(rows[i+1].speed_mm_s)-float(rows[i].speed_mm_s))>VE:
			i+=1;continue
		var lo:int=i
		while i<rows.size()-1 and M.gap(rows,i)<=GE and absf(float(rows[i+1].speed_mm_s)-float(rows[i].speed_mm_s))<=VE:i+=1
		var pools:Array=[]
		for j in range(lo,i+1):
			var mass:int=int(rows[j].mass_kg)
			pools.append({"lo":j,"hi":j,"mass":mass,"force":mass*float(rows[j].free_accel_mm_s2)})
			while pools.size()>=2:
				var a:Dictionary=pools[-2];var b:Dictionary=pools[-1]
				if float(a.force)*int(b.mass)<=float(b.force)*int(a.mass):break
				pools.pop_back();pools.pop_back()
				pools.append({"lo":int(a.lo),"hi":int(b.hi),"mass":int(a.mass)+int(b.mass),"force":float(a.force)+float(b.force)})
		for pool in pools:
			var accel:float=float(pool.force)/int(pool.mass)
			var reaction:float=0.0
			for j in range(int(pool.lo),int(pool.hi)+1):
				rows[j].accel_mm_s2=accel
				reaction+=int(rows[j].mass_kg)*(float(rows[j].free_accel_mm_s2)-accel)/1000.0
				if reaction< -0.000001:return {"status":"INVALID_REACTION"}
				if j<int(pool.hi) and reaction>0.000001:
					reactions.append({"rear_id":int(rows[j].id),"front_id":int(rows[j+1].id),"force_n":reaction})
			if absf(reaction)>0.000001:return {"status":"INVALID_REACTION"}
	return {"status":"PASS","reactions":reactions}

# Earliest closing quadratic root in the remaining interval; exact
# tangencies do not create impulses. Reject rather than mask penetration.
static func next_contact(gap:float,dv:float,da:float,remaining:float)->Dictionary:
	if gap< -GE:return {"status":"PENETRATION"}
	if gap<=GE and dv< -VE:return {"status":"CONTACT","time_s":0.0}
	if gap<=GE and absf(dv)<=VE:
		if da< -VE:return {"status":"UNRESOLVED_FORCE"}
		return {"status":"NONE"}
	var lo:float=0.0;var hi:float=remaining
	if dv>=0.0:
		if da>=0.0:return {"status":"NONE"}
		lo=dv/(-da)
		if lo>=hi:return {"status":"NONE"}
	elif da>0.0:hi=minf(hi,-dv/da)
	var end_gap:float=T.clearance(gap,dv,da,hi)
	if end_gap>GE:return {"status":"NONE"}
	if absf(end_gap)<=GE:
		return {"status":"CONTACT","time_s":hi} if dv+da*hi< -VE else {"status":"NONE"}
	for k in range(64):
		var mid:float=(lo+hi)*0.5
		if T.clearance(gap,dv,da,mid)>0.0:lo=mid
		else:hi=mid
	return {"status":"CONTACT","time_s":(lo+hi)*0.5}

static func step(input:Array,restitution:int=0)->Dictionary:
	if restitution!=0:return {"status":"UNSUPPORTED_RESTITUTION"}
	return step_with_model(input,0,Callable())

static func step_with_model(input:Array,restitution:int,model:Callable)->Dictionary:
	if restitution<0 or restitution>1000 or (restitution!=0 and not model.is_valid()):return {"status":"UNSUPPORTED_RESTITUTION"}
	if input.size()<2 or input.size()>M.MAX_ACTORS:return {"status":"INVALID_INPUT"}
	var rows:Array=[];var seen:Dictionary={}
	for actor in input:
		if not actor is Dictionary or not actor.has_all(["id","mass_kg","position_mm","speed_mm_s","free_accel_mm_s2"]):return {"status":"INVALID_INPUT"}
		for key in ["id","mass_kg","position_mm","speed_mm_s","free_accel_mm_s2"]:
			if typeof(actor[key])!=TYPE_INT:return {"status":"INVALID_INPUT"}
		var id:int=int(actor.id);var m:int=int(actor.mass_kg);var v:int=int(actor.speed_mm_s);var x:int=int(actor.position_mm);var a:int=int(actor.free_accel_mm_s2)
		if id<0 or seen.has(id) or m<R.MIN_MASS_KG or m>R.MAX_MASS_KG or v<0 or v>R.MAX_SPEED_MM_S or absi(x)>100000000000 or absi(a)>T.MAX_ACCEL:return {"status":"INVALID_INPUT"}
		seen[id]=true
		rows.append({"id":id,"mass_kg":m,"position_mm":x,"speed_mm_s":float(v),"free_accel_mm_s2":a})
	rows.sort_custom(func(a:Dictionary,b:Dictionary)->bool:return int(a.id)<int(b.id) if int(a.position_mm)==int(b.position_mm) else int(a.position_mm)<int(b.position_mm))
	var origin:int=int(rows[0].position_mm)
	if int(rows[-1].position_mm)-origin>30000000:return {"status":"INVALID_INPUT"}
	for row in rows:row.position_mm=float(int(row.position_mm)-origin)
	return integrate_local(rows,origin,restitution,model,false)

# Internal continuous entry. Callers must validate actor identities, numeric
# domains and geometry before calling; rows are private scratch state.
# Existing integer entry retains its strict initial-penetration policy.
static func integrate_local(rows:Array,origin:int,restitution:int,model:Callable,continuous:bool,trace_actor_work:bool=false)->Dictionary:
	var initial_positions:Dictionary={};var net_force:float=0.0
	for row in rows:
		initial_positions[int(row.id)]=float(row.position_mm)
		net_force+=int(row.mass_kg)*int(row.free_accel_mm_s2)
	for i in range(rows.size()-1):
		if M.gap(rows,i)<(-GE if continuous else 0.0):return {"status":"INITIAL_PENETRATION"}
	var p0:float=M.momentum(rows);var k0:float=M.kinetic(rows)
	var elapsed:float=0.0;var work:float=0.0;var loss:float=0.0
	var events:Array=[];var intervals:Array=[]
	while true:
		# Resolve all simultaneous closing contacts before applying continuous forces.
		var pools:Array=[];var i:int=0
		while i<rows.size()-1:
			if M.gap(rows,i)< -GE:return {"status":"NUMERICAL_FAILURE","reason":"penetration"}
			if M.gap(rows,i)>GE:
				i+=1;continue
			var lo:int=i
			while i<rows.size()-1 and M.gap(rows,i)<=GE:
				if M.gap(rows,i)< -GE:return {"status":"NUMERICAL_FAILURE","reason":"penetration"}
				i+=1
			if model.is_valid():
				var response:Dictionary=model.call(rows,lo,i,restitution)
				if response.status!="PASS":return response
				pools.append_array(response.pools)
			else:pools.append_array(M.resolve_component(rows,lo,i))
		if not pools.is_empty():
			var event_loss:float=0.0
			for pool in pools:
				if float(pool.dissipated_j)< -0.000001:return {"status":"NUMERICAL_FAILURE","reason":"energy injection"}
				event_loss+=float(pool.dissipated_j)
			loss+=event_loss
			events.append({"time_s":elapsed,"pools":pools,"dissipated_j":event_loss})
		if elapsed>=DT:break
		if intervals.size()>=MAX_EVENTS:return {"status":"EVENT_BUDGET_EXCEEDED"}
		var force_result:Dictionary=forces(rows)
		if force_result.status!="PASS":return force_result
		var remaining:float=DT-elapsed;var segment:float=remaining
		for j in range(rows.size()-1):
			var clearance:float=M.gap(rows,j)
			var dv:float=float(rows[j+1].speed_mm_s)-float(rows[j].speed_mm_s)
			var da:float=float(rows[j+1].accel_mm_s2)-float(rows[j].accel_mm_s2)
			# Do not silently absorb a positive restitution bounce whose entire
			# free flight falls below geometric resolution. Persistent contact
			# after inelastic collapse requires an explicit convergence law.
			if restitution>0 and clearance<=GE and dv>0.0 and da<0.0 and dv*dv/(-2.0*da)<=GE and 2.0*dv/(-da)<=remaining+TE:
				return {"status":"UNRESOLVED_REBOUND_SCALE"}
			var root:Dictionary=next_contact(clearance,dv,da,remaining)
			if root.status=="CONTACT":segment=minf(segment,float(root.time_s))
			elif root.status!="NONE":return {"status":"NUMERICAL_FAILURE","reason":str(root.status)}
		if segment<=TE:return {"status":"NUMERICAL_FAILURE","reason":"zero-time event"}
		var segment_work:float=0.0
		var actor_work:Array=[]
		for row in rows:
			var v:float=float(row.speed_mm_s);var a:float=float(row.accel_mm_s2)
			var next_v:float=v+a*segment
			if next_v<0.0 or next_v>R.MAX_SPEED_MM_S:return {"status":"UNSUPPORTED_SPEED_BOUNDARY"}
			var ds:float=T.travel(v,a,segment)
			row.position_mm=float(row.position_mm)+ds
			row.speed_mm_s=next_v
			var external:float=int(row.mass_kg)*int(row.free_accel_mm_s2)*ds/1000000.0
			segment_work+=external
			if trace_actor_work:
				var reaction_accel:float=a-float(row.free_accel_mm_s2)
				actor_work.append({"id":int(row.id),"external_work_j":external,"contact_work_j":int(row.mass_kg)*reaction_accel*ds/1000000.0,"contact_impulse_ns":int(row.mass_kg)*reaction_accel*segment/1000.0})
		work+=segment_work
		var interval:Dictionary={"start_s":elapsed,"end_s":elapsed+segment,"reactions":force_result.reactions,"external_work_j":segment_work}
		if trace_actor_work:interval.actor_work=actor_work
		intervals.append(interval)
		elapsed=DT if segment==remaining else elapsed+segment
	var min_gap:float=INF
	for i in range(rows.size()-1):min_gap=minf(min_gap,M.gap(rows,i)+C.LENGTH_MM)
	var p1:float=M.momentum(rows);var k1:float=M.kinetic(rows)
	var impulse:float=net_force*DT
	if min_gap<C.LENGTH_MM-GE or absf(p1-p0-impulse)>0.0001 or absf(k0+work-k1-loss)>0.00001 or loss< -0.000001:return {"status":"NUMERICAL_FAILURE","reason":"final invariants"}
	for row in rows:row["travel_mm"]=float(row.position_mm)-float(initial_positions[int(row.id)])
	return {"status":"CONTACT" if not events.is_empty() or intervals.any(func(s:Dictionary)->bool:return not s.reactions.is_empty()) else "NO_CONTACT","origin_mm":origin,"actors":rows,"events":events,"intervals":intervals,"elapsed_s":elapsed,"min_gap_mm":min_gap,"momentum_before_kg_mm_s":p0,"momentum_after_kg_mm_s":p1,"external_impulse_kg_mm_s":impulse,"energy_before_j":k0,"energy_after_j":k1,"external_work_j":work,"dissipated_j":loss}
