extends RefCounted
## 3.0.6.5.1 A: isolated one-dimensional impulse laboratory.
## A longitudinal swept rectangle is a candidate, not a certified collision.
## No sporting-state mutation, forced collision, damage or position correction.
const C=preload("res://experimental/hyper2/contact_3065.gd")
const MIN_MASS_KG:=500
const MAX_MASS_KG:=1000
const MAX_SPEED_MM_S:=106000
const REST_SCALE:=1000
const MAX_HISTORY:=256

# Exact rational post-contact velocities in mm/s, with shared denominator.
# Impulse numerator / denominator has units kg*mm/s (divide by 1000 for N*s).
# Restrict restitution to [0,1]. Energy is reported in joules as float64,
# while conservation of momentum and relative velocity are integer identities.
static func solve(rear_mass:int,front_mass:int,rear_speed:int,front_speed:int,restitution:int)->Dictionary:
	if rear_mass<MIN_MASS_KG or rear_mass>MAX_MASS_KG or front_mass<MIN_MASS_KG or front_mass>MAX_MASS_KG:return {}
	if rear_speed<0 or front_speed<0 or rear_speed>MAX_SPEED_MM_S or front_speed>MAX_SPEED_MM_S:return {}
	if restitution<0 or restitution>REST_SCALE or rear_speed<=front_speed:return {}
	var mass_sum:int=rear_mass+front_mass
	var denominator:int=REST_SCALE*mass_sum
	var closure:int=rear_speed-front_speed
	var impulse_numerator:int=rear_mass*front_mass*(REST_SCALE+restitution)*closure
	var rear_numerator:int=rear_speed*denominator-front_mass*(REST_SCALE+restitution)*closure
	var front_numerator:int=front_speed*denominator+rear_mass*(REST_SCALE+restitution)*closure
	# A physically valid elastic solution may reverse a light rear vehicle
	# against a much heavier stationary one. The current race kernel does
	# not support reverse travel or post-contact overspeed; mark incompatibility.
	var compatible:bool=rear_numerator>=0 and front_numerator>=0 and rear_numerator<=MAX_SPEED_MM_S*denominator and front_numerator<=MAX_SPEED_MM_S*denominator
	var vr:float=float(rear_numerator)/denominator/1000.0
	var vf:float=float(front_numerator)/denominator/1000.0
	var ur:float=float(rear_speed)/1000.0
	var uf:float=float(front_speed)/1000.0
	var before:float=0.5*(rear_mass*ur*ur+front_mass*uf*uf)
	var after:float=0.5*(rear_mass*vr*vr+front_mass*vf*vf)
	var e:float=float(restitution)/REST_SCALE
	var reduced:float=float(rear_mass)*front_mass/mass_sum
	var relative:float=float(closure)/1000.0
	var loss:float=0.5*reduced*relative*relative*(1.0-e*e)
	return {"denominator":denominator,"rear_numerator":rear_numerator,"front_numerator":front_numerator,"impulse_numerator":impulse_numerator,"momentum_before_numerator":(rear_mass*rear_speed+front_mass*front_speed)*denominator,"momentum_after_numerator":rear_mass*rear_numerator+front_mass*front_numerator,"closing_mm_s":closure,"separating_numerator":front_numerator-rear_numerator,"restitution_permille":restitution,"energy_before_j":before,"energy_after_j":after,"dissipated_j":loss,"forward_compatible":compatible}

# Admission is deliberately narrow. Initial overlaps and center crossings
# without a first longitudinal boundary are diagnostics, not impact impulses.
# Relative speed is interpolated from supplied pre/post velocity samples.
# The lab accepts only matching, forward-motion samples from the existing
# longitudinal/lateral swept geometry, never a synthetic random probability.
static func motion_valid(p0:Array,p1:Array,v0:int,v1:int)->bool:
	if p0.size()!=2 or p1.size()!=2 or v0<0 or v1<0 or v0>MAX_SPEED_MM_S or v1>MAX_SPEED_MM_S:return false
	for p in [p0,p1]:
		if typeof(p[0])!=TYPE_INT or typeof(p[1])!=TYPE_INT or absi(int(p[0]))>100000000000 or absi(int(p[1]))>2200:return false
	var ds:int=int(p1[0])-int(p0[0])
	# Production trapezoidal 200 ms integration, with a millimetre of
	# integer-remainder tolerance. Discontinuous pit/finish samples are rejected.
	return ds>=0 and ds<=C.MAX_STEP_MM and absi(int(p1[1])-int(p0[1]))<=280 and absi(10*ds-v0-v1)<=10

static func candidate(a0:Array,a1:Array,b0:Array,b1:Array,lap:int,va0:int,va1:int,vb0:int,vb1:int,ma:int,mb:int,restitution:int)->Dictionary:
	if lap<=2*C.SEARCH_MM or lap>30000000 or not motion_valid(a0,a1,va0,va1) or not motion_valid(b0,b1,vb0,vb1):return {}
	var hit:Dictionary=C.sweep(a0,a1,b0,b1,lap)
	if hit.is_empty() or hit.kind!="LONGITUDINAL" or int(hit.enter_ppm)<=0:return {}
	var t:int=int(hit.enter_ppm)
	var va:int=va0+(va1-va0)*t/C.FRACTION
	var vb:int=vb0+(vb1-vb0)*t/C.FRACTION
	var a_rear:bool=int(hit.start_long_mm)>0
	var result:Dictionary=solve(ma if a_rear else mb,mb if a_rear else ma,va if a_rear else vb,vb if a_rear else va,restitution)
	if result.is_empty():return {}
	result["a_is_rear"]=a_rear
	result["entry_ppm"]=t
	result["source_evidence"]=str(hit.evidence)
	return result

# Episode gate for controlled fixtures only. One accepted impulse proposal
# per continuous contact episode; separation clears the pair. A rejected
# boundary proposal cannot turn into an impulse on persistent overlap.
static func initial()->Dictionary:
	return {"schema":1,"total":0,"evicted":0,"active":{},"history":[]}

static func observe_pair(x:Dictionary,a_id:int,b_id:int,a0:Array,a1:Array,b0:Array,b1:Array,lap:int,va0:int,va1:int,vb0:int,vb1:int,ma:int,mb:int,restitution:int,tick:int)->Dictionary:
	if a_id<0 or b_id<0 or a_id==b_id or tick<1:return {}
	if lap<=2*C.SEARCH_MM or lap>30000000 or not motion_valid(a0,a1,va0,va1) or not motion_valid(b0,b1,vb0,vb1):return {}
	var key:String=C.pair_key(a_id,b_id)
	var hit:Dictionary=C.sweep(a0,a1,b0,b1,lap)
	var already:bool=x.active.has(key)
	if hit.is_empty() or not bool(hit.get("end_overlap",false)):x.active.erase(key)
	else:x.active[key]=true
	if already:return {}
	var response:Dictionary=candidate(a0,a1,b0,b1,lap,va0,va1,vb0,vb1,ma,mb,restitution)
	if response.is_empty():return {}
	x.total=int(x.total)+1
	response["id"]=int(x.total);response["tick"]=tick
	response["rear_id"]=a_id if bool(response.a_is_rear) else b_id
	response["front_id"]=b_id if bool(response.a_is_rear) else a_id
	x.history.append(response.duplicate(true))
	if x.history.size()>MAX_HISTORY:x.history.pop_front();x.evicted=int(x.evicted)+1
	return response
