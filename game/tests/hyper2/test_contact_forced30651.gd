extends SceneTree
const F=preload("res://experimental/hyper2/contact_forced_30651.gd")
const M=preload("res://experimental/hyper2/contact_multi_30651.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func actor(id:int,m:int,x:int,v:int,a:int)->Dictionary:
	return {"id":id,"mass_kg":m,"position_mm":x,"speed_mm_s":v,"free_accel_mm_s2":a}
func near(a:float,b:float,tol:float=0.000001)->bool:return absf(a-b)<=tol
func valid(r:Dictionary)->bool:
	if r.get("status") not in ["CONTACT","NO_CONTACT"]:return false
	if not near(r.elapsed_s,0.2) or float(r.min_gap_mm)<4999.999999 or not near(r.momentum_before_kg_mm_s+r.external_impulse_kg_mm_s,r.momentum_after_kg_mm_s,0.0001) or not near(r.energy_before_j+r.external_work_j-r.energy_after_j,r.dissipated_j,0.00001) or float(r.dissipated_j)< -0.000001:return false
	var last:float=0.0
	for segment in r.intervals:
		if not near(last,segment.start_s) or float(segment.end_s)<=last:return false
		for reaction in segment.reactions:
			if float(reaction.force_n)<=0.0:return false
		last=float(segment.end_s)
	return near(last,0.2)
func run()->void:
	var compressed:Dictionary=F.step([actor(1,700,0,20000,4000),actor(2,700,5000,20000,-2000)])
	ck(valid(compressed) and compressed.status=="CONTACT" and compressed.events.is_empty(),"sustained contact without duplicate impulse")
	ck(near(compressed.actors[0].speed_mm_s,20200) and near(compressed.actors[1].speed_mm_s,20200),"common constrained acceleration")
	ck(near(compressed.intervals[0].reactions[0].force_n,2100.0) and near(compressed.min_gap_mm,5000),"analytic compressive reaction")
	ck(near(compressed.external_work_j,5628.0) and near(compressed.dissipated_j,0),"no spurious dissipation in sustained contact")
	var three:Dictionary=F.step([actor(1,700,0,20000,6000),actor(2,700,5000,20000,0),actor(3,700,10000,20000,-3000)])
	ck(valid(three) and three.intervals[0].reactions.size()==2 and near(three.intervals[0].reactions[0].force_n,3500) and near(three.intervals[0].reactions[1].force_n,2800),"three-body force propagation")
	var separating:Dictionary=F.step([actor(1,700,0,20000,0),actor(2,700,5000,20000,4000)])
	ck(valid(separating) and separating.status=="NO_CONTACT" and separating.intervals[0].reactions.is_empty() and near(separating.min_gap_mm,5080),"no tensile reaction on separating acceleration")
	var release:Dictionary=F.step([actor(1,700,0,20000,10000),actor(2,700,5000,20000,0),actor(3,700,10000,20000,8000)])
	ck(valid(release) and release.intervals[0].reactions.size()==1 and near(release.actors[0].accel_mm_s2,5000) and near(release.actors[2].accel_mm_s2,8000),"separating neighbour not entrained by force")
	var recontact:Dictionary=F.step([actor(1,700,0,20000,20000),actor(2,700,5000,22000,-20000)])
	ck(valid(recontact) and recontact.events.size()==1 and near(recontact.events[0].time_s,0.1) and near(recontact.actors[0].speed_mm_s,21000),"delayed recontact after initial separation")
	ck(recontact.intervals.size()==2 and recontact.intervals[0].reactions.is_empty() and near(recontact.intervals[1].reactions[0].force_n,14000),"continuous reaction starts only after impact")
	var hidden:Dictionary=F.step([actor(1,700,0,24000,-20000),actor(2,700,5100,20000,20000)])
	ck(valid(hidden) and hidden.events.size()==1 and near(hidden.events[0].time_s,0.02928932188134524) and hidden.intervals[-1].reactions.is_empty(),"hidden contact then physical release")
	var tangent:Dictionary=F.step([actor(1,700,0,24000,-20000),actor(2,700,5200,20000,20000)])
	ck(valid(tangent) and tangent.status=="NO_CONTACT" and tangent.events.is_empty(),"tangent touch is not an impulse")
	var cascade_input:Array=[actor(1,700,0,60000,0),actor(2,700,6000,20000,0),actor(3,700,16000,0,0)]
	var cascade:Dictionary=F.step(cascade_input)
	var coasting:Array=[]
	for a in cascade_input:coasting.append({"id":a.id,"mass_kg":a.mass_kg,"position_mm":a.position_mm,"speed_mm_s":a.speed_mm_s})
	var d1:Dictionary=M.step(coasting)
	var parity:bool=valid(cascade) and d1.status=="CONTACT" and cascade.events.size()==d1.events.size() and near(cascade.dissipated_j,d1.dissipated_j,0.00001)
	if parity:
		for i in range(cascade.events.size()):
			parity=parity and near(cascade.events[i].time_s,d1.events[i].time_s,0.000000001)
		for i in range(cascade.actors.size()):
			parity=parity and near(cascade.actors[i].travel_mm,d1.actors[i].travel_mm) and near(cascade.actors[i].speed_mm_s,d1.actors[i].speed_mm_s)
	ck(parity,"D1 zero-force reduction")
	var reordered:Array=cascade_input.duplicate(true);reordered.reverse()
	ck(F.step(reordered)==cascade and cascade_input[0].position_mm==0,"order independent and input unchanged")
	ck(F.step([actor(1,700,0,20000,0),actor(2,700,4999,20000,0)]).status=="INITIAL_PENETRATION","no correction shove")
	ck(F.step([actor(1,700,0,0,-4000),actor(2,700,6000,20000,0)]).status=="UNSUPPORTED_SPEED_BOUNDARY","reverse speed boundary rejected")
	ck(F.step([actor(1,700,0,20000,0),actor(2,700,5000,20000,0)],250).status=="UNSUPPORTED_RESTITUTION","nonzero simultaneous restitution deferred")
	var full:Array=[]
	for i in range(24):full.append(actor(i,700,5000*i,20000,12000-1000*i))
	var stress:Dictionary=F.step(full)
	ck(valid(stress) and stress.events.is_empty() and stress.intervals[0].reactions.size()==23 and near(stress.actors[0].accel_mm_s2,500),"24-car continuous force stress")
	var cases:int=0;var passed:int=0;var max_p:float=0.0;var max_e:float=0.0
	for m1 in [641,700,787]:
		for m2 in [641,700,787]:
			for m3 in [641,700,787]:
				for base in [-4000,0,4000]:
					for ms in [50,100,150,200]:
						var d:int=5000+10000*ms/1000+2000*ms*ms/1000000
						var trial:Dictionary=F.step([actor(1,m1,0,40000,base+4000),actor(2,m2,d,30000,base),actor(3,m3,2*d,20000,base-4000)])
						var expected:float=float(m1*(40000+(base+4000)*0.2)+m2*(30000+base*0.2)+m3*(20000+(base-4000)*0.2))/(m1+m2+m3)
						cases+=1
						if valid(trial) and trial.events.size()==1 and near(trial.events[0].time_s,float(ms)/1000.0) and trial.actors.all(func(a:Dictionary)->bool:return near(a.speed_mm_s,expected)):
							passed+=1
							max_p=maxf(max_p,absf(trial.momentum_after_kg_mm_s-trial.momentum_before_kg_mm_s-trial.external_impulse_kg_mm_s))
							max_e=maxf(max_e,absf(trial.energy_before_j+trial.external_work_j-trial.energy_after_j-trial.dissipated_j))
	ck(cases==324 and passed==cases,"324 accelerated simultaneous contact cases")
	print("HYPER30651_FORCED "+JSON.stringify({"status":"PASS" if failures.is_empty() else "FAIL","checks":checks,"failures":failures,"parameter_cases":cases,"parameter_pass":passed,"max_momentum_error_kg_mm_s":max_p,"max_energy_error_j":max_e,"compression":compressed,"recontact":recontact,"scope":"isolated_accelerated_inelastic_multibody"}))
	quit(0 if failures.is_empty() else 1)
