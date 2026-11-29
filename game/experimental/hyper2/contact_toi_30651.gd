extends RefCounted
## 3.0.6.5.1 B — continuous longitudinal time-of-impact oracle.
## Controlled same-corridor two-car fixtures only. Coordinates are unwrapped
## relative to the rear car at the start of this tick. No live kernel mutation.
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const C=preload("res://experimental/hyper2/contact_3065.gd")
const DT:=0.2
const GAP_EPS:=0.0000001 # mm, numerical tolerance, not a clearance allowance
const SPEED_EPS:=0.000001 # mm/s
const MAX_ACCEL:=40000

static func travel(v:float,a:float,t:float)->float:
	return v*t+0.5*a*t*t

static func clearance(gap:float,dv:float,da:float,t:float)->float:
	return gap+travel(dv,da,t)

# Solve the first decreasing root of the quadratic gap. Looking at only
# endpoint positions misses contacts that occur and disappear within a tick.
# Partition at the relative-velocity zero; the chosen interval is monotone.
static func first_contact(gap:float,dv:float,da:float)->Dictionary:
	if not is_finite(gap) or not is_finite(dv) or not is_finite(da):return {"status":"INVALID_MOTION"}
	if gap<0.0:return {"status":"INITIAL_PENETRATION"}
	if gap==0.0 and dv< -SPEED_EPS:return {"status":"CONTACT","time_s":0.0}
	if gap==0.0 and absf(dv)<=SPEED_EPS and da<0.0:return {"status":"SUSTAINED_CONTACT_UNSUPPORTED"}
	var lo:float=0.0
	var hi:float=DT
	if dv>=0.0:
		if da>=0.0:return {"status":"NO_CONTACT"}
		lo=dv/(-da)
		if lo>=DT:return {"status":"NO_CONTACT"}
	elif da>0.0:
		hi=minf(DT,-dv/da)
	var end_gap:float=clearance(gap,dv,da,hi)
	if end_gap>GAP_EPS:return {"status":"NO_CONTACT"}
	if absf(end_gap)<=GAP_EPS:
		# A tangential touch without closing speed has no normal impulse.
		if dv+da*hi>= -SPEED_EPS:return {"status":"TANGENT_TOUCH","time_s":hi}
		return {"status":"CONTACT","time_s":hi}
	# The descending interval crosses zero. Fixed iterations avoid dependence
	# on wall-clock time and give a reproducible bracket at float64 precision.
	for i in range(64):
		var mid:float=(lo+hi)*0.5
		if clearance(gap,dv,da,mid)>0.0:lo=mid
		else:hi=mid
	var t:float=(lo+hi)*0.5
	if dv+da*t>= -SPEED_EPS:return {"status":"SUSTAINED_CONTACT_UNSUPPORTED"}
	return {"status":"CONTACT","time_s":t}

static func kinetic(m:int,v:float)->float:
	return 0.5*float(m)*v*v/1000000.0

# Before impact, constant acceleration; at the contact an instantaneous
# longitudinal impulse; after impact, coast for the remaining tick.
# The coast assumption is intentional for the isolated oracle: a later
# integrator must re-evaluate tyre/engine work and multi-car constraints.
# No position or speed clipping is allowed on unsupported responses.
static func step_pair(rear_mass:int,front_mass:int,gap_mm:int,rear_speed:int,front_speed:int,rear_accel:int,front_accel:int,restitution:int)->Dictionary:
	if rear_mass<R.MIN_MASS_KG or rear_mass>R.MAX_MASS_KG or front_mass<R.MIN_MASS_KG or front_mass>R.MAX_MASS_KG or restitution<0 or restitution>R.REST_SCALE:return {"status":"INVALID_INPUT"}
	if gap_mm<0 or gap_mm>30000000:return {"status":"INVALID_INPUT"}
	if absi(rear_accel)>MAX_ACCEL or absi(front_accel)>MAX_ACCEL:return {"status":"INVALID_INPUT"}
	for v in [float(rear_speed),float(front_speed),rear_speed+rear_accel*DT,front_speed+front_accel*DT]:
		if float(v)<0.0 or float(v)>R.MAX_SPEED_MM_S:return {"status":"UNSUPPORTED_FREE_MOTION"}
	var gap:float=float(gap_mm-C.LENGTH_MM)
	var event:Dictionary=first_contact(gap,float(front_speed-rear_speed),float(front_accel-rear_accel))
	if event.status in ["NO_CONTACT","TANGENT_TOUCH"]:
		var dsr:float=travel(rear_speed,rear_accel,DT)
		var dsf:float=travel(front_speed,front_accel,DT)
		return {"status":str(event.status),"rear_travel_mm":dsr,"front_travel_mm":dsf,"end_gap_mm":gap_mm+dsf-dsr,"rear_end_mm_s":rear_speed+rear_accel*DT,"front_end_mm_s":front_speed+front_accel*DT,"impulses":0}
	if event.status!="CONTACT":return event
	var t:float=float(event.time_s)
	var vr:float=rear_speed+rear_accel*t
	var vf:float=front_speed+front_accel*t
	var closure:float=vr-vf
	if closure<=SPEED_EPS:return {"status":"SUSTAINED_CONTACT_UNSUPPORTED"}
	var e:float=float(restitution)/R.REST_SCALE
	var reduced:float=float(rear_mass)*front_mass/(rear_mass+front_mass)
	var impulse:float=(1.0+e)*reduced*closure # kg mm/s
	var out_r:float=vr-impulse/rear_mass
	var out_f:float=vf+impulse/front_mass
	if out_r<0.0 or out_f<0.0 or out_r>R.MAX_SPEED_MM_S or out_f>R.MAX_SPEED_MM_S:return {"status":"UNSUPPORTED_RESPONSE","time_s":t,"rear_candidate_mm_s":out_r,"front_candidate_mm_s":out_f}
	var pre_r:float=travel(rear_speed,rear_accel,t)
	var pre_f:float=travel(front_speed,front_accel,t)
	var contact_gap:float=gap_mm+pre_f-pre_r
	var remaining:float=DT-t
	var dsr:float=pre_r+out_r*remaining
	var dsf:float=pre_f+out_f*remaining
	var end_gap:float=gap_mm+dsf-dsr
	if absf(contact_gap-C.LENGTH_MM)>GAP_EPS or end_gap<C.LENGTH_MM-GAP_EPS:return {"status":"NUMERICAL_FAILURE"}
	var pre_energy:float=kinetic(rear_mass,vr)+kinetic(front_mass,vf)
	var post_energy:float=kinetic(rear_mass,out_r)+kinetic(front_mass,out_f)
	var initial_energy:float=kinetic(rear_mass,rear_speed)+kinetic(front_mass,front_speed)
	var dissipated:float=0.5*reduced*closure*closure*(1.0-e*e)/1000000.0
	return {"status":"CONTACT","time_s":t,"remaining_s":remaining,"contact_gap_mm":contact_gap,"end_gap_mm":end_gap,"rear_travel_mm":dsr,"front_travel_mm":dsf,"rear_contact_mm_s":vr,"front_contact_mm_s":vf,"rear_end_mm_s":out_r,"front_end_mm_s":out_f,"impulse_ns":impulse/1000.0,"impulses":1,"momentum_before_kg_mm_s":rear_mass*vr+front_mass*vf,"momentum_after_kg_mm_s":rear_mass*out_r+front_mass*out_f,"energy_initial_j":initial_energy,"external_work_before_j":pre_energy-initial_energy,"energy_contact_before_j":pre_energy,"energy_contact_after_j":post_energy,"dissipated_j":dissipated}
