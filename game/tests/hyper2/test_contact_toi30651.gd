extends SceneTree
const T=preload("res://experimental/hyper2/contact_toi_30651.gd")
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const C=preload("res://experimental/hyper2/contact_3065.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func near(a:float,b:float,tol:float=0.000001)->bool:return absf(a-b)<=tol
func invariant(row:Dictionary,e:int)->bool:
	if row.get("status")!="CONTACT":return false
	return int(row.impulses)==1 and near(float(row.contact_gap_mm),C.LENGTH_MM) and float(row.end_gap_mm)>=C.LENGTH_MM-0.000001 and near(float(row.time_s)+float(row.remaining_s),T.DT) and near(float(row.momentum_before_kg_mm_s),float(row.momentum_after_kg_mm_s),0.00001) and near(float(row.front_end_mm_s)-float(row.rear_end_mm_s),(float(row.rear_contact_mm_s)-float(row.front_contact_mm_s))*e/1000.0) and float(row.dissipated_j)>=0.0 and near(float(row.energy_initial_j)+float(row.external_work_before_j)-float(row.energy_contact_after_j),float(row.dissipated_j),0.00001)
func run()->void:
	var hit:Dictionary=T.step_pair(650,780,9000,70000,30000,0,0,250)
	ck(invariant(hit,250),"constant speed impact invariants")
	ck(near(float(hit.get("time_s",-1)),0.1) and near(float(hit.get("remaining_s",-1)),0.1),"impact splits 200 ms tick")
	ck(near(float(hit.get("end_gap_mm",0)),6000.0),"remaining tick creates physical separation")
	var exact:Dictionary=R.solve(650,780,70000,30000,250)
	ck(near(float(hit.get("rear_end_mm_s",-1)),float(exact.rear_numerator)/int(exact.denominator)) and near(float(hit.get("front_end_mm_s",-1)),float(exact.front_numerator)/int(exact.denominator)),"continuous impulse agrees with exact rational oracle")
	var acc:Dictionary=T.step_pair(700,700,6200,30000,20000,20000,-20000,250)
	ck(invariant(acc,250) and near(float(acc.get("time_s",-1)),0.1),"accelerated contact solves quadratic")
	ck(near(float(acc.get("rear_contact_mm_s",0)),32000) and near(float(acc.get("front_contact_mm_s",0)),18000),"use velocity at actual contact")
	ck(near(float(acc.get("external_work_before_j",0)),16800.0),"separate external work before impulse")
	var end:Dictionary=T.step_pair(700,700,7800,30000,20000,20000,-20000,250)
	ck(invariant(end,250) and near(float(end.get("time_s",-1)),0.2) and near(float(end.get("end_gap_mm",0)),5000.0),"contact exactly at tick end")
	var zero:Dictionary=T.step_pair(700,700,5000,30000,20000,0,0,0)
	ck(invariant(zero,0) and near(float(zero.get("time_s",-1)),0) and near(float(zero.get("end_gap_mm",0)),5000.0),"touching closing pair at tick start")
	var no_hit:Dictionary=T.step_pair(700,700,30000,30000,20000,1000,-1000,250)
	ck(no_hit.status=="NO_CONTACT" and no_hit.impulses==0 and near(no_hit.rear_travel_mm,6020) and near(no_hit.front_travel_mm,3980),"uninterrupted motion unchanged")
	var tangent:Dictionary=T.step_pair(700,700,5200,24000,20000,-20000,20000,250)
	ck(tangent.status=="TANGENT_TOUCH" and tangent.impulses==0 and near(tangent.end_gap_mm,5200),"tangency is not an impulse")
	var hidden:Dictionary=T.step_pair(700,700,5100,24000,20000,-20000,20000,250)
	ck(invariant(hidden,250) and float(hidden.get("time_s",1))<0.1,"detect contact despite separated tick endpoints")
	var recontact:Dictionary=T.step_pair(700,700,5000,20000,24000,20000,-20000,250)
	ck(recontact.status=="NO_CONTACT" or (invariant(recontact,250) and near(recontact.time_s,0.2)),"initial separation does not trigger immediate impulse")
	ck(T.step_pair(700,700,4999,30000,20000,0,0,250).status=="INITIAL_PENETRATION","initial penetration excluded")
	ck(T.step_pair(700,700,5000,20000,20000,1000,-1000,250).status=="SUSTAINED_CONTACT_UNSUPPORTED","sustained compressive force deferred")
	ck(T.step_pair(500,1000,6000,70000,0,0,0,1000).status=="UNSUPPORTED_RESPONSE","reverse response not clipped")
	ck(T.step_pair(1000,500,6000,106000,90000,0,0,1000).status=="UNSUPPORTED_RESPONSE","overspeed response not clipped")
	ck(T.step_pair(700,700,6000,100,0,-10000,0,250).status=="UNSUPPORTED_FREE_MOTION","free motion reversal excluded")
	ck(T.step_pair(700,700,6000,30000,20000,0,0,1001).status=="INVALID_INPUT","invalid restitution")
	var count:int=0;var passed:int=0
	var max_time_error:float=0.0
	for mr in [650,780]:
		for mf in [650,780]:
			for ar in [-8000,0,8000]:
				for af in [-8000,0,8000]:
					for ms in [0,50,100,150,200]:
						for e in [0,250,1000]:
							var g:int=C.LENGTH_MM+10000*ms/1000+(ar-af)*ms*ms/2000000
							var row:Dictionary=T.step_pair(mr,mf,g,30000,20000,ar,af,e)
							count+=1
							if invariant(row,e):
								var err:float=absf(float(row.time_s)-float(ms)/1000.0)
								max_time_error=maxf(max_time_error,err)
								if err<=0.00000001:passed+=1
	ck(count==540 and passed==count,"540 analytic time-of-impact cases and invariants")
	ck(T.step_pair(650,780,9000,70000,30000,0,0,250)==hit,"deterministic repeated result")
	print("HYPER30651_TOI "+JSON.stringify({"status":"PASS" if failures.is_empty() else "FAIL","checks":checks,"failures":failures,"parameter_cases":count,"parameter_pass":passed,"max_time_error_s":max_time_error,"example":hit,"scope":"isolated_continuous_two_car_tick"}))
	quit(0 if failures.is_empty() else 1)
