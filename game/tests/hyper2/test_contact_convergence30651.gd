extends SceneTree
const D=preload("res://experimental/hyper2/contact_convergence_30651.gd")
const B=preload("res://experimental/hyper2/contact_restitution_30651.gd")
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
	if not near(r.elapsed_s,0.2) or float(r.min_gap_mm)<4999.999999:return false
	if not near(r.momentum_before_kg_mm_s+r.external_impulse_kg_mm_s,r.momentum_after_kg_mm_s,0.0001) or not near(r.energy_before_j+r.external_work_j-r.energy_after_j,r.dissipated_j,0.00001) or float(r.dissipated_j)< -0.000001:return false
	var last:float=-1.0
	for event in r.events:
		if float(event.time_s)<=last:return false
		last=float(event.time_s)
		for pool in event.pools:
			if float(pool.dissipated_j)< -0.000001:return false
			if pool.has("regularized"):
				if bool(pool.regularized)!=(int(pool.effective_restitution_permille)!=int(pool.requested_restitution_permille)):return false
				if bool(pool.regularized):
					if pool.effective_restitution_permille!=0 or pool.suppressed_rebound_budget_j<0.0 or not near(pool.rebound_energy_j,0,0.00001):return false
				for edge in pool.edges:
					if float(edge.impulse_ns)< -0.0000001:return false
	for segment in r.intervals:
		for reaction in segment.reactions:
			if float(reaction.force_n)<=0.0:return false
	return true
# Independent recurrence for two touching bodies subject to constant
# relative acceleration -20000 mm/s². Flight times are 2*rebound/20000.
func analytic(closure:float,e:int)->Dictionary:
	var times:Array=[];var effective:Array=[];var t:float=0.0
	for i in range(276):
		if t>0.2+0.000000000001:break
		times.append(t)
		# Explicit independent threshold, not a call into the new model.
		var reduced:bool=closure<=50.0 or closure*e/1000.0<=0.5
		effective.append(0 if reduced else e)
		if reduced:break
		closure*=float(e)/1000.0
		t+=closure/10000.0
	return {"times":times,"effective":effective}
func matches(r:Dictionary,expected:Dictionary)->bool:
	if not valid(r) or r.events.size()!=expected.times.size():return false
	for i in range(r.events.size()):
		var event:Dictionary=r.events[i]
		if not near(event.time_s,expected.times[i],0.000000001) or event.pools.size()!=1:return false
		if int(event.pools[0].effective_restitution_permille)!=int(expected.effective[i]):return false
	if int(expected.effective[-1])==0:
		if not near(r.actors[0].speed_mm_s,r.actors[1].speed_mm_s) or r.intervals[-1].reactions.size()!=1:return false
	return true
func run()->void:
	var input:Array=[actor(1,700,0,21000,10000),actor(2,700,5000,20000,-10000)]
	var before:Array=input.duplicate(true)
	ck(D.step(input,0)==B.step(input,0),"zero restitution exact D2B parity")
	ck(D.step(input,1000)==B.step(input,1000),"elastic exact D2B parity")
	ck(D.step(input,1001).status=="INVALID_RESTITUTION","invalid restitution rejected")
	for e in [100,250,500]:
		ck(B.step(input,e).status=="UNRESOLVED_REBOUND_SCALE","previous unresolved collapse preserved %d"%e)
		var r:Dictionary=D.step(input,e)
		ck(matches(r,analytic(1000,e)) and r.events[-1].pools[0].regularized,"collapse converges to sustained compression %d"%e)
		ck(near(r.intervals[-1].reactions[0].force_n,7000),"analytic final compression force %d"%e)
	var finite:Dictionary=D.step(input,750)
	ck(matches(finite,analytic(1000,750)) and finite.events.size()==4 and not finite.events[-1].pools[0].regularized,"finite rebounds not suppressed")
	ck(input==before,"input immutable")
	input.reverse()
	ck(D.step(input,250)==D.step(before,250),"roster order deterministic")
	var tiny:Array=[actor(1,700,0,20100),actor(2,700,5000,20000)]
	var small:Dictionary=D.step(tiny,1)
	ck(valid(small) and small.events.size()==1 and small.events[0].pools[0].regularized and near(small.actors[0].speed_mm_s,20050),"subresolution rebound explicitly dissipated")
	ck(near(small.events[0].pools[0].suppressed_rebound_budget_j,0.00000175,0.00000001),"suppressed rebound energy budget")
	var triple:Dictionary=D.step([actor(1,700,0,20020,4000),actor(2,700,5000,20000),actor(3,700,10000,19980,-4000)],500)
	ck(valid(triple) and triple.events.size()==1 and triple.events[0].pools[0].regularized and triple.intervals[0].reactions.size()==2,"three-car low-speed compression")
	ck(near(triple.dissipated_j,0.28,0.00001) and near(triple.intervals[0].reactions[0].force_n,2800),"three-car energy and force budget")
	var full:Array=[]
	for i in range(24):full.append(actor(i,700,5000*i,20046-2*i,12000-1000*i))
	var stress:Dictionary=D.step(full,500)
	ck(valid(stress) and stress.events.size()==1 and stress.events[0].pools[0].regularized and stress.intervals[0].reactions.size()==23 and near(stress.actors[0].speed_mm_s,20123),"24-body low-speed collapse stress")
	var high:Array=[actor(1,700,0,40000),actor(2,700,5000,10000),actor(3,700,10000,20000)]
	var h:Dictionary=D.step(high,500);var old:Dictionary=B.step(high,500)
	ck(valid(h) and h.actors==old.actors and near(h.dissipated_j,old.dissipated_j) and not h.events[0].pools[0].regularized,"high-energy coupled impact unchanged")
	ck(D.step([actor(1,700,0,30000),actor(2,700,4999,20000)],500).status=="INITIAL_PENETRATION","initial overlap still rejected")
	ck(D.step([actor(1,500,0,70000),actor(2,1000,5000,0)],750).status=="UNSUPPORTED_RESPONSE","reverse response still rejected")
	var count:int=0;var passed:int=0;var max_p:float=0.0;var max_e:float=0.0
	for mr in [641,700,787]:
		for mf in [641,700,787]:
			for e in [100,250,500,750]:
				for closing in [40,100,1000]:
					var r:Dictionary=D.step([actor(1,mr,0,20000+closing,10000),actor(2,mf,5000,20000,-10000)],e)
					count+=1
					if matches(r,analytic(closing,e)):
						passed+=1
						max_p=maxf(max_p,absf(r.momentum_after_kg_mm_s-r.momentum_before_kg_mm_s-r.external_impulse_kg_mm_s))
						max_e=maxf(max_e,absf(r.energy_before_j+r.external_work_j-r.energy_after_j-r.dissipated_j))
	ck(count==108 and passed==count,"108 low-speed recurrence and energy cases")
	print("HYPER30651_CONVERGENCE "+JSON.stringify({"status":"PASS" if failures.is_empty() else "FAIL","checks":checks,"failures":failures,"parameter_cases":count,"parameter_pass":passed,"max_momentum_error_kg_mm_s":max_p,"max_energy_error_j":max_e,"example":D.step(before,500),"scope":"isolated_velocity_dependent_restitution"}))
	quit(0 if failures.is_empty() else 1)
