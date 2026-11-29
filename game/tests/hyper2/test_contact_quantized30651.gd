extends SceneTree
const Q=preload("res://experimental/hyper2/contact_quantized_30651.gd")
const T=preload("res://experimental/hyper2/contact_toi_30651.gd")
const C=preload("res://experimental/hyper2/contact_3065.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func invariant(q:Dictionary)->bool:
	if q.get("status")!="CONTACT":return false
	return int(q.momentum_before_kg_um_s)==int(q.momentum_after_kg_um_s) and int(q.separating_um_s)>=0 and int(q.separating_um_s)<=int(q.closing_um_s) and float(q.dissipated_j)>=0.0 and float(q.restitution_error)<=float(q.lattice_stride_um_s)/int(q.closing_um_s)+0.000000000001
func motion_invariant(q:Dictionary)->bool:
	if not invariant(q):return false
	if int(q.end_gap_um)<C.LENGTH_MM*1000 or absi(int(q.rear_travel_um))>22000000 or absi(int(q.front_travel_um))>22000000:return false
	if absf(float(q.pre_quantization_momentum_error_kg_um_s))>1000.001 or absf(float(q.pre_quantization_energy_error_j))>0.107:return false
	if float(q.rear_position_error_um)>0.000001 or float(q.rear_position_error_um)<-1.000001 or float(q.front_position_error_um)>0.000001 or float(q.front_position_error_um)<-1.000001:return false
	for pair in [[q.rear_distance,q.rear_travel_um],[q.front_distance,q.front_travel_um],[q.rear_speed,q.rear_speed_um_s],[q.front_speed,q.front_speed_um_s]]:
		if int(pair[0].whole)*1000+int(pair[0].remainder)!=int(pair[1]) or int(pair[0].remainder)<0 or int(pair[0].remainder)>=1000:return false
	return true
func run()->void:
	var elastic:Dictionary=Q.impulse(700,700,70000000,30000000,1000)
	ck(invariant(elastic) and elastic.rear_speed_um_s==30000000 and elastic.front_speed_um_s==70000000,"exact elastic equal-mass exchange")
	var inelastic:Dictionary=Q.impulse(700,700,70000000,30000000,0)
	ck(invariant(inelastic) and inelastic.rear_speed_um_s==inelastic.front_speed_um_s,"exact common velocity")
	var coprime:Dictionary=Q.impulse(641,787,70000001,30000000,250)
	ck(invariant(coprime) and coprime.lattice_stride_um_s==1428,"coprime masses preserve exact momentum")
	ck(Q.impulse(641,787,30000001,30000000,0).status=="UNREPRESENTABLE_IMPULSE","unrepresentable micro-closure rejected")
	ck(Q.impulse(700,700,30000000,30000000,250).status=="NONCLOSING","nonclosing pair rejected")
	ck(Q.impulse(500,1000,70000000,0,1000).status=="UNSUPPORTED_RESPONSE","reverse response not clipped")
	ck(Q.impulse(1000,500,106000000,90000000,1000).status=="UNSUPPORTED_RESPONSE","overspeed response not clipped")
	ck(Q.impulse(700,700,70000000,30000000,1001).status=="INVALID_INPUT","invalid restitution")
	var q:Dictionary=Q.propose(650,780,9000,70000,30000,0,0,250)
	ck(motion_invariant(q),"fixed-point residual motion")
	ck(q.end_gap_um==6000000 and q.rear_travel_um+q.end_gap_um==9000000+q.front_travel_um,"no penetration or distance inconsistency")
	var no_hit:Dictionary=T.step_pair(700,700,30000,30000,20000,1000,-1000,250)
	ck(Q.propose(700,700,30000,30000,20000,1000,-1000,250)==no_hit,"no-contact oracle unchanged")
	ck(Q.propose(700,700,4999,30000,20000,0,0,250).status=="INITIAL_PENETRATION","initial penetration not corrected by shove")
	var hidden:Dictionary=Q.propose(641,787,5100,24000,20000,-20000,20000,250)
	ck(motion_invariant(hidden) and float(hidden.time_s)<0.1,"non-grid impact time and hidden contact")
	var end:Dictionary=Q.propose(641,787,7800,30000,20000,20000,-20000,250)
	ck(motion_invariant(end) and end.end_gap_um==5000000,"end-of-tick contact exactly nonpenetrating")
	var zero:Dictionary=Q.propose(641,787,5000,30000,20000,0,0,0)
	ck(motion_invariant(zero) and zero.end_gap_um>=5000000,"inelastic contact retains nonnegative gap")
	var count:int=0;var passed:int=0
	var max_restitution_error:float=0.0;var max_energy_rounding:float=0.0
	var max_momentum_rounding:float=0.0
	for mr in [641,650,780]:
		for mf in [650,780,787]:
			for ar in [-8000,0,8000]:
				for af in [-8000,0,8000]:
					for ms in [0,50,100,150,200]:
						for e in [0,250,1000]:
							var gap:int=C.LENGTH_MM+10000*ms/1000+(ar-af)*ms*ms/2000000
							var row:Dictionary=Q.propose(mr,mf,gap,30000,20000,ar,af,e)
							count+=1
							if motion_invariant(row):
								passed+=1
								max_restitution_error=maxf(max_restitution_error,float(row.restitution_error))
								max_energy_rounding=maxf(max_energy_rounding,absf(float(row.pre_quantization_energy_error_j)))
								max_momentum_rounding=maxf(max_momentum_rounding,absf(float(row.pre_quantization_momentum_error_kg_um_s)))
	ck(count==1215 and passed==count,"1215 quantized contact cases satisfy exact momentum and geometric bounds")
	ck(Q.propose(650,780,9000,70000,30000,0,0,250)==q,"deterministic proposal")
	print("HYPER30651_QUANTIZED "+JSON.stringify({"status":"PASS" if failures.is_empty() else "FAIL","checks":checks,"failures":failures,"parameter_cases":count,"parameter_pass":passed,"max_restitution_error":max_restitution_error,"max_pre_energy_rounding_j":max_energy_rounding,"max_pre_momentum_rounding_kg_um_s":max_momentum_rounding,"example":q,"scope":"isolated_fixed_point_pair_proposals"}))
	quit(0 if failures.is_empty() else 1)
