extends RefCounted
## Stage C: canonical fixed-point pair proposal, isolated from race state.
## 1 mm = 1000 um. Integer micro-speed impulse conserves quantized momentum
## exactly and cannot increase relative kinetic energy. No separation shove.
const T=preload("res://experimental/hyper2/contact_toi_30651.gd")
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const C=preload("res://experimental/hyper2/contact_3065.gd")
const SCALE:=1000

static func gcd(a:int,b:int)->int:
	while b!=0:
		var r:int=a%b
		a=b;b=r
	return a

static func impulse(mr:int,mf:int,ur:int,uf:int,e:int)->Dictionary:
	if mr<R.MIN_MASS_KG or mr>R.MAX_MASS_KG or mf<R.MIN_MASS_KG or mf>R.MAX_MASS_KG:return {"status":"INVALID_INPUT"}
	if ur<0 or uf<0 or ur>R.MAX_SPEED_MM_S*SCALE or uf>R.MAX_SPEED_MM_S*SCALE or e<0 or e>1000:return {"status":"INVALID_INPUT"}
	var closing:int=ur-uf
	if closing<=0:return {"status":"NONCLOSING"}
	var g:int=gcd(mr,mf)
	var rear_step:int=mf/g;var front_step:int=mr/g
	var stride:int=rear_step+front_step
	# An integer impulse multiple preserves momentum. Choose a separating
	# multiple no larger than the elastic limit. Very small closure may
	# have no admissible multiple; reject rather than inject energy.
	var low:int=(closing+stride-1)/stride
	var high:int=2*closing/stride
	if low>high:return {"status":"UNREPRESENTABLE_IMPULSE"}
	var ideal_num:int=(1000+e)*closing
	var ideal_den:int=1000*stride
	var k:int=clampi((ideal_num+ideal_den/2)/ideal_den,low,high)
	var vr:int=ur-rear_step*k;var vf:int=uf+front_step*k
	if vr<0 or vf<0 or vr>R.MAX_SPEED_MM_S*SCALE or vf>R.MAX_SPEED_MM_S*SCALE:return {"status":"UNSUPPORTED_RESPONSE"}
	var separation:int=vf-vr
	var reduced:float=float(mr)*mf/(mr+mf)
	var loss:float=0.5*reduced*(float(closing)*closing-float(separation)*separation)/1000000000000.0
	return {"status":"CONTACT","rear_speed_um_s":vr,"front_speed_um_s":vf,"pre_rear_um_s":ur,"pre_front_um_s":uf,"closing_um_s":closing,"separating_um_s":separation,"impulse_kg_um_s":mr*(ur-vr),"momentum_before_kg_um_s":mr*ur+mf*uf,"momentum_after_kg_um_s":mr*vr+mf*vf,"dissipated_j":loss,"effective_restitution":float(separation)/closing,"restitution_error":absf(float(separation)/closing-float(e)/1000.0),"lattice_stride_um_s":stride}

static func split_nonnegative(value:int)->Dictionary:
	return {"whole":value/SCALE,"remainder":value%SCALE}

# Input geometry and acceleration use the homologated continuous oracle.
# No-contact returns the oracle unchanged and never replaces legacy motion.
# Contact-time velocities are rounded to nearest um/s, with the rounding
# budget exposed separately from the exact integer impulse identity.
static func propose(mr:int,mf:int,gap_mm:int,ur:int,uf:int,ar:int,af:int,e:int)->Dictionary:
	var oracle:Dictionary=T.step_pair(mr,mf,gap_mm,ur,uf,ar,af,e)
	if oracle.status!="CONTACT":return oracle
	var t:float=float(oracle.time_s)
	var pre_r:int=roundi(float(oracle.rear_contact_mm_s)*SCALE)
	var pre_f:int=roundi(float(oracle.front_contact_mm_s)*SCALE)
	var q:Dictionary=impulse(mr,mf,pre_r,pre_f,e)
	if q.status!="CONTACT":return q
	var remain:float=T.DT-t
	var pre_pos:float=T.travel(ur,ar,t)*SCALE
	# The exact contact constraint identifies the front centre as rear+L.
	# Both final coordinates share the same pre-impact origin; monotone
	# flooring cannot reduce their separation below integer car length.
	var rear_exact:float=pre_pos+int(q.rear_speed_um_s)*remain
	var front_exact:float=pre_pos+int(q.front_speed_um_s)*remain
	var rear_um:int=floori(rear_exact)
	var front_um:int=floori(front_exact)+C.LENGTH_MM*SCALE
	var front_travel_um:int=front_um-gap_mm*SCALE
	if rear_um<0 or front_travel_um<0 or front_um-rear_um<C.LENGTH_MM*SCALE:return {"status":"NUMERICAL_FAILURE"}
	var energy_quantized:float=T.kinetic(mr,float(pre_r)/SCALE)+T.kinetic(mf,float(pre_f)/SCALE)
	q["time_s"]=t;q["remaining_s"]=remain
	q["rear_travel_um"]=rear_um;q["front_travel_um"]=front_travel_um
	q["end_gap_um"]=front_um-rear_um
	q["rear_distance"]=split_nonnegative(rear_um);q["front_distance"]=split_nonnegative(front_travel_um)
	q["rear_speed"]=split_nonnegative(int(q.rear_speed_um_s));q["front_speed"]=split_nonnegative(int(q.front_speed_um_s))
	q["pre_quantization_momentum_error_kg_um_s"]=float(q.momentum_before_kg_um_s)-float(oracle.momentum_before_kg_mm_s)*SCALE
	q["pre_quantization_energy_error_j"]=energy_quantized-float(oracle.energy_contact_before_j)
	q["rear_position_error_um"]=float(rear_um)-rear_exact
	q["front_position_error_um"]=float(front_um-C.LENGTH_MM*SCALE)-front_exact
	q["oracle_end_gap_mm"]=float(oracle.end_gap_mm)
	return q
