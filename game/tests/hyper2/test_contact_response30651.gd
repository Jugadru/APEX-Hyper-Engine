extends SceneTree
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const C=preload("res://experimental/hyper2/contact_3065.gd")
const LAP:=1000000
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func conserved(row:Dictionary)->bool:
	if row.is_empty():return false
	return int(row.momentum_before_numerator)==int(row.momentum_after_numerator) and int(row.separating_numerator)==int(row.restitution_permille)*int(row.closing_mm_s)*int(row.denominator)/1000 and float(row.dissipated_j)>=0.0 and absf(float(row.energy_before_j)-float(row.energy_after_j)-float(row.dissipated_j))<0.00001
func run()->void:
	var elastic:Dictionary=R.solve(700,700,70000,30000,1000)
	ck(conserved(elastic),"elastic momentum and energy")
	ck(int(elastic.rear_numerator)/int(elastic.denominator)==30000 and int(elastic.front_numerator)/int(elastic.denominator)==70000,"equal masses exchange velocities")
	var inelastic:Dictionary=R.solve(700,700,70000,30000,0)
	ck(conserved(inelastic) and inelastic.rear_numerator==inelastic.front_numerator,"perfectly inelastic common velocity")
	ck(absf(float(inelastic.dissipated_j)-280000.0)<0.00001,"energy loss in joules")
	var partial:Dictionary=R.solve(650,780,70000,30000,250)
	ck(conserved(partial) and partial.forward_compatible,"unequal mass partial restitution")
	ck(float(partial.dissipated_j)>0.0 and float(partial.energy_after_j)<float(partial.energy_before_j),"passive energy loss")
	ck(R.solve(700,700,30000,70000,250).is_empty(),"separating pair rejected")
	ck(R.solve(700,700,30000,30000,250).is_empty(),"zero closure rejected")
	ck(R.solve(0,700,70000,30000,250).is_empty(),"invalid mass rejected")
	ck(R.solve(700,700,70000,30000,1001).is_empty(),"active restitution rejected")
	ck(R.solve(700,700,-1,0,250).is_empty(),"negative input speed rejected")
	ck(not R.solve(500,1000,70000,0,1000).forward_compatible,"reverse result flagged, not clamped")
	ck(not R.solve(1000,500,106000,90000,1000).forward_compatible,"overspeed result flagged, not clamped")
	var good:int=0;var cases:int=0
	for ma in [500,650,700,1000]:
		for mb in [500,650,780,1000]:
			for vr in [10001,30000,70000,106000]:
				for vf in [0,10000]:
					for e in [0,100,250,500,1000]:
						cases+=1
						if conserved(R.solve(ma,mb,vr,vf,e)):good+=1
	ck(good==cases,"all parameter grid momentum and energy invariants")
	var a0:Array=[0,0];var a1:Array=[14000,0];var b0:Array=[9000,0];var b1:Array=[15000,0]
	var hit:Dictionary=R.candidate(a0,a1,b0,b1,LAP,70000,70000,30000,30000,650,780,250)
	ck(not hit.is_empty() and hit.a_is_rear and int(hit.entry_ppm)==500000 and conserved(hit),"first longitudinal boundary admission")
	var swapped:Dictionary=R.candidate(b0,b1,a0,a1,LAP,30000,30000,70000,70000,780,650,250)
	ck(not swapped.is_empty() and not swapped.a_is_rear and swapped.impulse_numerator==hit.impulse_numerator,"actor order invariant")
	var wrapped:Dictionary=R.candidate([LAP-7000,0],[LAP+7000,0],[2000,0],[8000,0],LAP,70000,70000,30000,30000,650,780,250)
	ck(not wrapped.is_empty() and wrapped.entry_ppm==hit.entry_ppm,"wrapped track admission")
	ck(R.candidate([0,0],[14000,0],[9000,2200],[15000,2200],LAP,70000,70000,30000,30000,650,780,250).is_empty(),"separated lateral corridor rejected")
	ck(R.candidate([0,0],[14000,0],[4000,0],[10000,0],LAP,70000,70000,30000,30000,650,780,250).is_empty(),"initial overlap not impact")
	ck(R.candidate([0,0],[10000,280],[0,2000],[10000,1720],LAP,50000,50000,50000,50000,650,780,250).is_empty(),"lateral impact deferred")
	ck(R.candidate(a0,a1,b0,b1,LAP,30000,30000,70000,70000,650,780,250).is_empty(),"nonclosing velocity sample rejected")
	ck(R.candidate([0,0],[50000,0],b0,b1,LAP,70000,70000,30000,30000,650,780,250).is_empty(),"invalid movement rejected")
	var x:Dictionary=R.initial()
	var first:Dictionary=R.observe_pair(x,1,2,a0,a1,b0,b1,LAP,70000,70000,30000,30000,650,780,250,1)
	ck(not first.is_empty() and x.total==1 and x.active.has("1:2"),"one proposal at new contact")
	var duplicate:Dictionary=R.observe_pair(x,2,1,b0,b1,a0,a1,LAP,30000,30000,70000,70000,780,650,250,2)
	ck(duplicate.is_empty() and x.total==1,"persistent pair not counted twice")
	var invalid:Dictionary=R.observe_pair(x,1,2,[0,0],[50000,0],b0,b1,LAP,70000,70000,30000,30000,650,780,250,3)
	ck(invalid.is_empty() and x.active.has("1:2") and x.total==1,"invalid observation does not clear episode")
	ck(not R.motion_valid(a0,a1,30000,30000),"inconsistent velocity and distance rejected")
	R.observe_pair(x,1,2,[14000,0],[14000,0],[25000,0],[25000,0],LAP,0,0,0,0,650,780,250,3)
	ck(x.active.is_empty(),"separation clears pair gate")
	var next:Dictionary=R.observe_pair(x,1,2,a0,a1,b0,b1,LAP,70000,70000,30000,30000,650,780,250,4)
	ck(not next.is_empty() and x.total==2 and next.id==2,"new episode admitted after separation")
	var mirror:Dictionary=R.initial()
	R.observe_pair(mirror,1,2,a0,a1,b0,b1,LAP,70000,70000,30000,30000,650,780,250,1)
	ck(mirror.history[0]==x.history[0],"reproducible response")
	var copied:Dictionary=first.duplicate(true);first.rear_id=999
	ck(x.history[0]==copied,"history isolated from returned proposal")
	for i in range(300):
		R.observe_pair(x,1,2,[14000,0],[14000,0],[25000,0],[25000,0],LAP,0,0,0,0,650,780,250,5+i*2)
		R.observe_pair(x,1,2,a0,a1,b0,b1,LAP,70000,70000,30000,30000,650,780,250,6+i*2)
	ck(x.total==302 and x.history.size()==256 and x.evicted==46,"bounded history accounting")
	print("HYPER30651_RESPONSE "+JSON.stringify({"status":"PASS" if failures.is_empty() else "FAIL","checks":checks,"failures":failures,"parameter_cases":cases,"parameter_pass":good,"example":partial,"scope":"isolated_longitudinal_proposals"}))
	quit(0 if failures.is_empty() else 1)
