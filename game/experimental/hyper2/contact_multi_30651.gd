extends RefCounted
## Stage D1: chronological same-corridor multi-body coasting oracle.
## Perfectly inelastic simultaneous impacts use mass-weighted isotonic
## projection (pool adjacent violators). No arbitrary sequential pair order.
## Float64 oracle only; Stage C remains the integer two-body reference.
const C=preload("res://experimental/hyper2/contact_3065.gd")
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const DT:=0.2
const GAP_EPS:=0.000001 # mm numerical tolerance, not extra clearance
const SPEED_EPS:=0.000001 # mm/s
const TIME_EPS:=0.000000000001
const MAX_ACTORS:=24
const MAX_EVENTS:=276

static func momentum(rows:Array)->float:
	var total:float=0.0
	for row in rows:total+=int(row.mass_kg)*float(row.speed_mm_s)
	return total

static func kinetic(rows:Array)->float:
	var total:float=0.0
	for row in rows:
		var v:float=float(row.speed_mm_s)/1000.0
		total+=0.5*int(row.mass_kg)*v*v
	return total

static func gap(rows:Array,i:int)->float:
	return float(rows[i+1].position_mm)-float(rows[i].position_mm)-C.LENGTH_MM

static func advance(rows:Array,dt:float)->void:
	for row in rows:row.position_mm=float(row.position_mm)+float(row.speed_mm_s)*dt

# On a touching component, solve the perfectly inelastic unilateral
# impact projection v_0 <= v_1 <= ... . Each merged pool conserves its
# own momentum; the projection is unique for strictly positive masses.
# A separating neighbour need not be entrained in the collision.
static func resolve_component(rows:Array,lo:int,hi:int)->Array:
	var pools:Array=[]
	for i in range(lo,hi+1):
		var m:int=int(rows[i].mass_kg)
		var p:float=m*float(rows[i].speed_mm_s)
		pools.append({"lo":i,"hi":i,"mass":m,"momentum":p})
		while pools.size()>=2:
			var a:Dictionary=pools[-2];var b:Dictionary=pools[-1]
			if float(a.momentum)*int(b.mass)<=float(b.momentum)*int(a.mass):break
			pools.pop_back();pools.pop_back()
			pools.append({"lo":int(a.lo),"hi":int(b.hi),"mass":int(a.mass)+int(b.mass),"momentum":float(a.momentum)+float(b.momentum)})
	var changed:Array=[]
	for pool in pools:
		if int(pool.lo)==int(pool.hi):continue
		var v:float=float(pool.momentum)/int(pool.mass)
		var members:Array=[];var old_energy:float=0.0;var active:bool=false
		for i in range(int(pool.lo),int(pool.hi)+1):
			var old:float=float(rows[i].speed_mm_s)
			active=active or absf(old-v)>SPEED_EPS
			old_energy+=0.5*int(rows[i].mass_kg)*old*old/1000000.0
			members.append({"id":int(rows[i].id),"mass_kg":int(rows[i].mass_kg),"before_mm_s":old,"after_mm_s":v})
			rows[i].speed_mm_s=v
		if active:
			var new_energy:float=0.5*int(pool.mass)*v*v/1000000.0
			changed.append({"members":members,"mass_kg":int(pool.mass),"momentum_before_kg_mm_s":float(pool.momentum),"momentum_after_kg_mm_s":int(pool.mass)*v,"dissipated_j":old_energy-new_energy})
	return changed

# Accept only unwrapped, forward, same-corridor, integer start samples.
# No live mutation, position shoves, or forced impulses on separated cars.
# e>0 is deliberately unsupported for simultaneous impacts: sequential
# pair restitution would make the result depend on arbitrary actor order.
static func step(input:Array,restitution:int=0)->Dictionary:
	if restitution!=0:return {"status":"UNSUPPORTED_RESTITUTION"}
	if input.size()<2 or input.size()>MAX_ACTORS:return {"status":"INVALID_INPUT"}
	var rows:Array=[];var seen:Dictionary={}
	for actor in input:
		if not actor is Dictionary or not actor.has_all(["id","mass_kg","position_mm","speed_mm_s"]):return {"status":"INVALID_INPUT"}
		for key in ["id","mass_kg","position_mm","speed_mm_s"]:
			if typeof(actor[key])!=TYPE_INT:return {"status":"INVALID_INPUT"}
		var id:int=int(actor.id);var m:int=int(actor.mass_kg);var v:int=int(actor.speed_mm_s);var x:int=int(actor.position_mm)
		if id<0 or seen.has(id) or m<R.MIN_MASS_KG or m>R.MAX_MASS_KG or v<0 or v>R.MAX_SPEED_MM_S or absi(x)>100000000000:return {"status":"INVALID_INPUT"}
		seen[id]=true
		rows.append({"id":id,"mass_kg":m,"position_mm":x,"speed_mm_s":float(v)})
	rows.sort_custom(func(a:Dictionary,b:Dictionary)->bool:return int(a.id)<int(b.id) if int(a.position_mm)==int(b.position_mm) else int(a.position_mm)<int(b.position_mm))
	var origin:int=int(rows[0].position_mm)
	var initial_positions:Dictionary={}
	if int(rows[-1].position_mm)-origin>30000000:return {"status":"INVALID_INPUT"}
	for row in rows:
		row.position_mm=float(int(row.position_mm)-origin)
		initial_positions[int(row.id)]=float(row.position_mm)
	for i in range(rows.size()-1):
		if gap(rows,i)<0.0:return {"status":"INITIAL_PENETRATION"}
	var p0:float=momentum(rows);var k0:float=kinetic(rows)
	var elapsed:float=0.0;var events:Array=[];var dissipated:float=0.0
	while true:
		var remaining:float=DT-elapsed
		var next:float=remaining+1.0
		for i in range(rows.size()-1):
			var distance:float=gap(rows,i)
			if distance< -GAP_EPS:return {"status":"NUMERICAL_FAILURE","reason":"penetration"}
			var closure:float=float(rows[i].speed_mm_s)-float(rows[i+1].speed_mm_s)
			if closure<=SPEED_EPS:continue
			var t:float=maxf(0.0,distance)/closure
			if t<=remaining+TIME_EPS:next=minf(next,t)
		if next>remaining+TIME_EPS:
			advance(rows,remaining);elapsed=DT
			break
		if events.size()>=MAX_EVENTS:return {"status":"EVENT_BUDGET_EXCEEDED"}
		next=minf(next,remaining)
		advance(rows,next);elapsed+=next
		var pools:Array=[];var i:int=0
		while i<rows.size()-1:
			if gap(rows,i)>GAP_EPS:
				i+=1;continue
			var lo:int=i
			while i<rows.size()-1 and gap(rows,i)<=GAP_EPS:i+=1
			pools.append_array(resolve_component(rows,lo,i))
		if pools.is_empty():return {"status":"NUMERICAL_FAILURE","reason":"no closing pool at event"}
		var loss:float=0.0
		for pool in pools:
			if float(pool.dissipated_j)< -0.000001:return {"status":"NUMERICAL_FAILURE","reason":"energy injection"}
			loss+=float(pool.dissipated_j)
		dissipated+=loss
		events.append({"time_s":elapsed,"pools":pools,"dissipated_j":loss})
		if elapsed>=DT:break
	var min_gap:float=INF
	for i in range(rows.size()-1):min_gap=minf(min_gap,gap(rows,i)+C.LENGTH_MM)
	var p1:float=momentum(rows);var k1:float=kinetic(rows)
	if min_gap<C.LENGTH_MM-GAP_EPS or absf(p1-p0)>0.00001 or absf(k0-k1-dissipated)>0.00001 or dissipated< -0.000001:return {"status":"NUMERICAL_FAILURE","reason":"final invariants"}
	for row in rows:
		row["travel_mm"]=float(row.position_mm)-float(initial_positions[int(row.id)])
		# Keep local coordinates for high precision. Absolute coordinate is
		# origin_mm + position_mm; do not round here.
	return {"status":"CONTACT" if not events.is_empty() else "NO_CONTACT","origin_mm":origin,"actors":rows,"events":events,"event_count":events.size(),"elapsed_s":elapsed,"min_gap_mm":min_gap,"momentum_before_kg_mm_s":p0,"momentum_after_kg_mm_s":p1,"energy_before_j":k0,"energy_after_j":k1,"dissipated_j":dissipated}
