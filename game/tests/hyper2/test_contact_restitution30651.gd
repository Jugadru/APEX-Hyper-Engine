extends SceneTree
const B=preload("res://experimental/hyper2/contact_restitution_30651.gd")
const F=preload("res://experimental/hyper2/contact_forced_30651.gd")
const T=preload("res://experimental/hyper2/contact_toi_30651.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func actor(id:int,m:int,x:int,v:int,a:int=0)->Dictionary:
	return {"id":id,"mass_kg":m,"position_mm":x,"speed_mm_s":v,"free_accel_mm_s2":a}
func near(a:float,b:float,tol:float=0.000001)->bool:return absf(a-b)<=tol
func valid(r:Dictionary)->bool:
	if r.get("status") not in ["CONTACT","NO_CONTACT"]:return false
	if not near(r.elapsed_s,0.2) or float(r.min_gap_mm)<4999.999999 or not near(r.momentum_before_kg_mm_s+r.external_impulse_kg_mm_s,r.momentum_after_kg_mm_s,0.0001) or not near(r.energy_before_j+r.external_work_j-r.energy_after_j,r.dissipated_j,0.00001) or float(r.dissipated_j)< -0.000001:return false
	var previous:float=-1.0
	for event in r.events:
		if float(event.time_s)<=previous:return false
		previous=float(event.time_s)
		for pool in event.pools:
			if not near(pool.momentum_before_kg_mm_s,pool.momentum_after_kg_mm_s,0.0001) or float(pool.dissipated_j)< -0.000001:return false
			if pool.has("edges"):
				if float(pool.reprojection_loss_j)< -0.00001:return false
				for edge in pool.edges:
					if float(edge.impulse_ns)< -0.0000001:return false
	return true
func run()->void:
	var pair:Array=[actor(1,650,0,70000),actor(2,780,9000,30000)]
	var p:Dictionary=B.step(pair,250)
	var oracle:Dictionary=T.step_pair(650,780,9000,70000,30000,0,0,250)
	ck(valid(p) and p.events.size()==1 and near(p.events[0].time_s,oracle.time_s) and near(p.actors[0].speed_mm_s,oracle.rear_end_mm_s) and near(p.actors[1].speed_mm_s,oracle.front_end_mm_s) and near(p.dissipated_j,oracle.dissipated_j),"two-body Newton reduction")
	ck(near(p.actors[0].travel_mm,oracle.rear_travel_mm) and near(p.actors[1].travel_mm,oracle.front_travel_mm),"residual motion parity")
	ck(B.step(pair,0)==F.step(pair),"zero restitution delegates exactly to D2A")
	var three:Array=[actor(7,700,0,60000),actor(1,700,8000,30000),actor(9,700,16000,0)]
	var original:Array=three.duplicate(true)
	var elastic:Dictionary=B.step(three,1000)
	ck(valid(elastic) and elastic.events.size()==1 and near(elastic.dissipated_j,0) and near(elastic.actors[0].speed_mm_s,0) and near(elastic.actors[2].speed_mm_s,60000),"elastic symmetric triple")
	var half:Dictionary=B.step(three,500)
	ck(valid(half) and near(half.actors[0].speed_mm_s,15000) and near(half.actors[1].speed_mm_s,30000) and near(half.actors[2].speed_mm_s,45000),"coupled rebound velocities")
	ck(near(half.dissipated_j,472500) and near(half.events[0].pools[0].rebound_energy_j,157500),"analytic rebound energy budget")
	ck(three==original,"input untouched")
	three.reverse()
	ck(B.step(three,500)==half,"roster order independent")
	var mixed:Dictionary=B.step([actor(1,700,0,40000),actor(2,700,5000,10000),actor(3,700,10000,20000)],500)
	ck(valid(mixed) and mixed.events.size()==1 and mixed.events[0].pools[0].correction_pools==1 and near(mixed.actors[0].speed_mm_s,15000) and near(mixed.actors[1].speed_mm_s,27500) and near(mixed.actors[2].speed_mm_s,27500),"mixed closing and separating neighbours reprojected")
	ck(float(mixed.events[0].pools[0].reprojection_loss_j)>0,"coupled correction accounts for extra dissipation")
	var free:Dictionary=B.step([actor(1,700,0,20000),actor(2,700,5000,30000)],1000)
	ck(valid(free) and free.status=="NO_CONTACT" and free.events.is_empty(),"separating touch has no impulse")
	var accelerated:Dictionary=B.step([actor(1,700,0,30000,20000),actor(2,700,6200,20000,-20000)],500)
	ck(valid(accelerated) and accelerated.events.size()==1 and near(accelerated.events[0].time_s,0.1) and near(accelerated.actors[0].speed_mm_s,23500) and near(accelerated.actors[1].speed_mm_s,26500),"accelerations continue after rebound")
	var repeat:Dictionary=B.step([actor(1,700,0,21000,10000),actor(2,700,5000,20000,-10000)],1000)
	ck(valid(repeat) and repeat.events.size()==3 and near(repeat.events[0].time_s,0) and near(repeat.events[1].time_s,0.1) and near(repeat.events[2].time_s,0.2),"chronological repeated elastic recontact")
	ck(B.step([actor(1,500,0,70000),actor(2,1000,5000,0)],1000).status=="UNSUPPORTED_RESPONSE","reverse response not clipped")
	ck(B.step([actor(1,1000,0,106000),actor(2,500,5000,90000)],1000).status=="UNSUPPORTED_RESPONSE","overspeed response not clipped")
	var collapse:Array=[actor(1,700,0,21000,10000),actor(2,700,5000,20000,-10000)]
	for e in [100,250,500]:
		ck(B.step(collapse,e).status=="UNRESOLVED_REBOUND_SCALE","sub-resolution collapse explicitly rejected %d"%e)
	var finite:Dictionary=B.step(collapse,750)
	ck(valid(finite) and finite.events.size()==4,"finite dissipative recontacts within tick")
	ck(B.step(pair,1001).status=="INVALID_RESTITUTION","invalid restitution rejected")
	ck(B.step([actor(1,700,0,30000),actor(2,700,4999,20000)],500).status=="INITIAL_PENETRATION","penetration not repaired by shove")
	var full:Array=[]
	for i in range(24):full.append(actor(i,700,5000*i,96000-4000*i))
	var stress:Dictionary=B.step(full,1000)
	ck(valid(stress) and stress.events.size()==1 and stress.events[0].pools[0].members.size()==24 and near(stress.actors[0].speed_mm_s,4000) and near(stress.actors[-1].speed_mm_s,96000),"24-body elastic stress")
	var cases:int=0;var passed:int=0;var max_p:float=0.0;var max_e:float=0.0
	for m1 in [641,700,787]:
		for m2 in [641,700,787]:
			for m3 in [641,700,787]:
				for ms in [50,100,150,200]:
					for e in [100,500,1000]:
						var d:int=5000+20000*ms/1000
						var trial:Dictionary=B.step([actor(1,m1,0,50000),actor(2,m2,d,30000),actor(3,m3,2*d,10000)],e)
						var avg:float=float(m1*50000+m2*30000+m3*10000)/(m1+m2+m3)
						cases+=1
						if valid(trial) and trial.events.size()==1 and near(trial.events[0].time_s,float(ms)/1000.0) and near(trial.actors[0].speed_mm_s,avg+(avg-50000)*e/1000.0) and near(trial.actors[2].speed_mm_s,avg+(avg-10000)*e/1000.0):
							passed+=1
							max_p=maxf(max_p,absf(trial.momentum_after_kg_mm_s-trial.momentum_before_kg_mm_s-trial.external_impulse_kg_mm_s))
							max_e=maxf(max_e,absf(trial.energy_before_j+trial.external_work_j-trial.energy_after_j-trial.dissipated_j))
	ck(cases==324 and passed==cases,"324 simultaneous restitution cases")
	print("HYPER30651_RESTITUTION "+JSON.stringify({"status":"PASS" if failures.is_empty() else "FAIL","checks":checks,"failures":failures,"parameter_cases":cases,"parameter_pass":passed,"max_momentum_error_kg_mm_s":max_p,"max_energy_error_j":max_e,"mixed":mixed,"repeat":repeat,"scope":"isolated_energetic_multibody_restitution"}))
	quit(0 if failures.is_empty() else 1)
