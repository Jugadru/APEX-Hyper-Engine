extends RefCounted
## D2E: persistent binary64 laboratory state, independent of sporting state.
## Preserve sub-mm values between ticks; no repeated integer conversion.
## Checkpoints are local trusted binary Variants, not untrusted network data.
const F=preload("res://experimental/hyper2/contact_forced_30651.gd")
const B=preload("res://experimental/hyper2/contact_restitution_30651.gd")
const D=preload("res://experimental/hyper2/contact_convergence_30651.gd")
const M=preload("res://experimental/hyper2/contact_multi_30651.gd")
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const T=preload("res://experimental/hyper2/contact_toi_30651.gd")
const C=preload("res://experimental/hyper2/contact_3065.gd")
const SCHEMA:=1
const MAX_TICKS:=100000
const MAX_ORIGIN:=100000000000
const MAX_SPAN:=30000000.0

static func finite_number(v:Variant)->bool:
	return typeof(v)==TYPE_FLOAT and is_finite(float(v))

static func valid(s:Variant)->bool:
	if not s is Dictionary or s.size()!=10 or not s.has_all(["schema","tick","origin_mm","restitution","actors","initial_momentum","initial_energy","external_impulse","external_work","dissipated"]):return false
	for k in ["schema","tick","origin_mm","restitution"]:
		if typeof(s[k])!=TYPE_INT:return false
	if s.schema!=SCHEMA or s.tick<0 or s.tick>MAX_TICKS or s.origin_mm< -MAX_ORIGIN or s.origin_mm>MAX_ORIGIN or s.restitution<0 or s.restitution>1000:return false
	for k in ["initial_momentum","initial_energy","external_impulse","external_work","dissipated"]:
		if not finite_number(s[k]) or absf(float(s[k]))>1.0e16:return false
	if s.initial_momentum<0.0 or s.initial_energy<0.0 or s.dissipated< -0.000001:return false
	if not s.actors is Array or s.actors.size()<2 or s.actors.size()>M.MAX_ACTORS:return false
	var seen:Dictionary={};var previous:float=-1.0
	for a in s.actors:
		if not a is Dictionary or a.size()!=4 or not a.has_all(["id","mass_kg","position_mm","speed_mm_s"]):return false
		if typeof(a.id)!=TYPE_INT or typeof(a.mass_kg)!=TYPE_INT or a.id<0 or seen.has(a.id) or a.mass_kg<R.MIN_MASS_KG or a.mass_kg>R.MAX_MASS_KG:return false
		if not finite_number(a.position_mm) or not finite_number(a.speed_mm_s) or a.position_mm<0.0 or a.position_mm>MAX_SPAN+1.0 or a.speed_mm_s<0.0 or a.speed_mm_s>R.MAX_SPEED_MM_S:return false
		if previous>=0.0 and float(a.position_mm)-previous<C.LENGTH_MM-F.GE:return false
		seen[a.id]=true;previous=float(a.position_mm)
	if float(s.actors[0].position_mm)>=1.0 or float(s.actors[-1].position_mm)-float(s.actors[0].position_mm)>MAX_SPAN:return false
	# Bound accumulated numerical residual by the declared per-tick oracle
	# tolerances, with a small allowance for summation at large values.
	var n:float=maxf(1.0,float(s.tick))
	if absf(M.momentum(s.actors)-float(s.initial_momentum)-float(s.external_impulse))>0.00011*n:return false
	if absf(float(s.initial_energy)+float(s.external_work)-M.kinetic(s.actors)-float(s.dissipated))>0.000011*n:return false
	return true

static func initial(input:Array,restitution:int)->Dictionary:
	if restitution<0 or restitution>1000 or input.size()<2 or input.size()>M.MAX_ACTORS:return {}
	var rows:Array=[];var seen:Dictionary={}
	for a in input:
		if not a is Dictionary or not a.has_all(["id","mass_kg","position_mm","speed_mm_s"]):return {}
		for k in ["id","mass_kg","position_mm","speed_mm_s"]:
			if typeof(a[k])!=TYPE_INT:return {}
		if a.id<0 or seen.has(a.id) or a.mass_kg<R.MIN_MASS_KG or a.mass_kg>R.MAX_MASS_KG or a.position_mm< -MAX_ORIGIN or a.position_mm>MAX_ORIGIN or a.speed_mm_s<0 or a.speed_mm_s>R.MAX_SPEED_MM_S:return {}
		seen[a.id]=true
		rows.append({"id":int(a.id),"mass_kg":int(a.mass_kg),"position_mm":int(a.position_mm),"speed_mm_s":float(a.speed_mm_s)})
	rows.sort_custom(func(a:Dictionary,b:Dictionary)->bool:return int(a.id)<int(b.id) if a.position_mm==b.position_mm else int(a.position_mm)<int(b.position_mm))
	var origin:int=int(rows[0].position_mm)
	for a in rows:a.position_mm=float(int(a.position_mm)-origin)
	var state:Dictionary={"schema":SCHEMA,"tick":0,"origin_mm":origin,"restitution":restitution,"actors":rows,"initial_momentum":M.momentum(rows),"initial_energy":M.kinetic(rows),"external_impulse":0.0,"external_work":0.0,"dissipated":0.0}
	return state if valid(state) else {}

# Transactional: caller's state and controls are never modified. Acceleration
# commands are sampled afresh for every tick; invalid motion leaves no state.
static func step(s:Dictionary,controls:Dictionary)->Dictionary:
	if not valid(s) or int(s.tick)>=MAX_TICKS:return {"status":"INVALID_STATE"}
	if controls.size()!=s.actors.size():return {"status":"INVALID_CONTROLS"}
	var rows:Array=s.actors.duplicate(true)
	for a in rows:
		if not controls.has(a.id) or typeof(controls[a.id])!=TYPE_INT:return {"status":"INVALID_CONTROLS"}
		var accel:int=int(controls[a.id])
		if accel< -T.MAX_ACCEL or accel>T.MAX_ACCEL:return {"status":"INVALID_CONTROLS"}
		a["free_accel_mm_s2"]=accel
	var e:int=int(s.restitution)
	var model:Callable=Callable()
	if e==1000:model=B.resolve
	elif e>0:model=D.resolve
	var report:Dictionary=F.integrate_local(rows,int(s.origin_mm),e,model,true)
	if report.status not in ["CONTACT","NO_CONTACT"]:return report
	var shift:int=floori(float(report.actors[0].position_mm))
	var next_rows:Array=[]
	for a in report.actors:
		next_rows.append({"id":int(a.id),"mass_kg":int(a.mass_kg),"position_mm":float(a.position_mm)-shift,"speed_mm_s":float(a.speed_mm_s)})
	var next:Dictionary={"schema":SCHEMA,"tick":int(s.tick)+1,"origin_mm":int(s.origin_mm)+shift,"restitution":e,"actors":next_rows,"initial_momentum":s.initial_momentum,"initial_energy":s.initial_energy,"external_impulse":float(s.external_impulse)+float(report.external_impulse_kg_mm_s),"external_work":float(s.external_work)+float(report.external_work_j),"dissipated":float(s.dissipated)+float(report.dissipated_j)}
	if not valid(next):return {"status":"PERSISTENCE_INVARIANT_FAILURE"}
	return {"status":str(report.status),"state":next,"report":report}

static func checkpoint(s:Dictionary)->PackedByteArray:
	if not valid(s):return PackedByteArray()
	return var_to_bytes(s)

static func restore(data:PackedByteArray)->Dictionary:
	if data.is_empty() or data.size()>32768:return {}
	# bytes_to_var disallows object deserialization. This API is for local
	# trusted checkpoints; schema validation is not authenticity checking.
	var decoded:Variant=bytes_to_var(data)
	if not valid(decoded):return {}
	var s:Dictionary=decoded
	if var_to_bytes(s)!=data:return {}
	return s
