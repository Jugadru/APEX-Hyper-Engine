extends SceneTree
const M=preload("res://experimental/hyper2/contact_multi_30651.gd")
const T=preload("res://experimental/hyper2/contact_toi_30651.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func actor(id:int,m:int,x:int,v:int)->Dictionary:
	return {"id":id,"mass_kg":m,"position_mm":x,"speed_mm_s":v}
func near(a:float,b:float,tol:float=0.000001)->bool:return absf(a-b)<=tol
func valid(r:Dictionary)->bool:
	if r.get("status") not in ["CONTACT","NO_CONTACT"]:return false
	return near(float(r.elapsed_s),0.2) and float(r.min_gap_mm)>=4999.999999 and near(r.momentum_before_kg_mm_s,r.momentum_after_kg_mm_s,0.00001) and near(float(r.energy_before_j)-float(r.energy_after_j),float(r.dissipated_j),0.00001) and float(r.dissipated_j)>=-0.000001
func run()->void:
	var inputs:Array=[actor(11,700,0,60000),actor(2,700,8000,30000),actor(7,700,16000,0)]
	var original:Array=inputs.duplicate(true)
	var r:Dictionary=M.step(inputs)
	ck(valid(r) and r.event_count==1 and near(r.events[0].time_s,0.1),"three-car simultaneous contact")
	ck(r.events[0].pools.size()==1 and r.events[0].pools[0].members.size()==3,"one simultaneous coupled pool")
	ck(r.actors.all(func(a:Dictionary)->bool:return near(a.speed_mm_s,30000.0)),"mass-weighted common speed")
	ck(near(r.dissipated_j,630000.0),"three-car exact analytic loss")
	ck(inputs==original,"input unchanged")
	inputs.reverse()
	ck(M.step(inputs)==r,"roster reversal invariant")
	var shifted:Array=original.duplicate(true)
	for a in shifted:a.position_mm+=987654321
	var sh:Dictionary=M.step(shifted)
	ck(valid(sh) and sh.actors==r.actors and sh.events==r.events and sh.origin_mm==987654321,"translation invariance")
	var chain:Dictionary=M.step([actor(1,700,0,60000),actor(2,700,6000,20000),actor(3,700,16000,0)])
	ck(valid(chain) and chain.event_count==2,"chronological cascade")
	ck(near(chain.events[0].time_s,0.025) and near(chain.events[1].time_s,0.1375),"cascade analytic event times")
	ck(chain.actors.all(func(a:Dictionary)->bool:return near(a.speed_mm_s,80000.0/3.0)),"second impact redistributes cluster momentum")
	var release:Dictionary=M.step([actor(1,700,0,10000),actor(2,700,5000,40000),actor(3,700,10000,0)])
	ck(valid(release) and release.event_count==1 and release.events[0].pools[0].members.size()==2 and near(release.actors[0].speed_mm_s,10000),"separating neighbour not entrained")
	var pushed:Dictionary=M.step([actor(1,700,0,40000),actor(2,700,5000,10000),actor(3,700,10000,20000)])
	ck(valid(pushed) and pushed.events[0].pools[0].members.size()==3,"impulse propagates through initially separating touching neighbour when required")
	var independent:Dictionary=M.step([actor(1,700,0,40000),actor(2,700,7000,20000),actor(3,700,100000,40000),actor(4,700,107000,20000)])
	ck(valid(independent) and independent.event_count==1 and independent.events[0].pools.size()==2,"independent simultaneous clusters")
	var free:Dictionary=M.step([actor(1,700,0,20000),actor(2,700,5000,30000)])
	ck(valid(free) and free.status=="NO_CONTACT" and free.event_count==0 and near(free.actors[0].travel_mm,4000),"no impulse on separating contact")
	var steady:Dictionary=M.step([actor(1,700,0,20000),actor(2,700,5000,20000)])
	ck(valid(steady) and steady.status=="NO_CONTACT" and near(steady.min_gap_mm,5000),"coasting sustained equal velocity requires no impulse")
	var pair:Dictionary=M.step([actor(1,650,0,70000),actor(2,780,9000,30000)])
	var oracle:Dictionary=T.step_pair(650,780,9000,70000,30000,0,0,0)
	ck(valid(pair) and near(pair.actors[0].speed_mm_s,oracle.rear_end_mm_s) and near(pair.actors[1].travel_mm,oracle.front_travel_mm) and near(pair.dissipated_j,oracle.dissipated_j),"two-body reduction agrees with stage B")
	ck(M.step([actor(1,700,0,30000),actor(2,700,4999,10000)]).status=="INITIAL_PENETRATION","penetration rejected")
	ck(M.step([actor(1,700,0,30000),actor(1,700,6000,10000)]).status=="INVALID_INPUT","duplicate identity rejected")
	ck(M.step([actor(1,700,0,30000),actor(2,700,6000,10000)],250).status=="UNSUPPORTED_RESTITUTION","nonzero simultaneous restitution explicitly deferred")
	var long_chain:Array=[]
	for i in range(24):long_chain.append(actor(i,700,5000*i,96000-4000*i))
	var full:Dictionary=M.step(long_chain)
	ck(valid(full) and full.event_count==1 and full.events[0].pools[0].members.size()==24 and near(full.actors[0].speed_mm_s,50000),"24-car simultaneous stress fixture")
	var passed:int=0;var cases:int=0;var max_momentum_error:float=0.0;var max_energy_error:float=0.0
	for m1 in [641,700,787]:
		for m2 in [641,700,787]:
			for m3 in [641,700,787]:
				for ms in [50,100,150,200]:
					var distance:int=5000+20000*ms/1000
					var trial:Dictionary=M.step([actor(3,m1,0,50000),actor(1,m2,distance,30000),actor(2,m3,2*distance,10000)])
					var speed:float=float(m1*50000+m2*30000+m3*10000)/(m1+m2+m3)
					cases+=1
					if valid(trial) and trial.event_count==1 and near(trial.events[0].time_s,float(ms)/1000.0) and trial.actors.all(func(a:Dictionary)->bool:return near(a.speed_mm_s,speed)):
						passed+=1
						max_momentum_error=maxf(max_momentum_error,absf(trial.momentum_before_kg_mm_s-trial.momentum_after_kg_mm_s))
						max_energy_error=maxf(max_energy_error,absf(trial.energy_before_j-trial.energy_after_j-trial.dissipated_j))
	ck(cases==108 and passed==cases,"108 simultaneous three-body analytic cases")
	print("HYPER30651_MULTI "+JSON.stringify({"status":"PASS" if failures.is_empty() else "FAIL","checks":checks,"failures":failures,"parameter_cases":cases,"parameter_pass":passed,"max_momentum_error_kg_mm_s":max_momentum_error,"max_energy_error_j":max_energy_error,"example":r,"cascade":chain,"scope":"isolated_inelastic_same_corridor_multibody"}))
	quit(0 if failures.is_empty() else 1)
