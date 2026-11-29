extends SceneTree
const P=preload("res://experimental/hyper2/contact_persistent_30651.gd")
const D=preload("res://experimental/hyper2/contact_convergence_30651.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func actor(id:int,m:int,x:int,v:int)->Dictionary:
	return {"id":id,"mass_kg":m,"position_mm":x,"speed_mm_s":v}
func near(a:float,b:float,tol:float=0.000001)->bool:return absf(a-b)<=tol
func ok(r:Dictionary)->bool:
	return r.get("status") in ["CONTACT","NO_CONTACT"] and P.valid(r.get("state"))
func absolute(s:Dictionary,i:int)->float:
	return float(s.origin_mm)+float(s.actors[i].position_mm)
func run()->void:
	var pair:Array=[actor(7,641,0,50000),actor(2,787,9000,10000)]
	var s:Dictionary=P.initial(pair,0)
	ck(P.valid(s) and s.tick==0,"valid initial state")
	var reversed:Array=pair.duplicate(true);reversed.reverse()
	ck(P.checkpoint(P.initial(reversed,0))==P.checkpoint(s),"canonical actor ordering")
	var before:PackedByteArray=P.checkpoint(s)
	var first:Dictionary=P.step(s,{7:0,2:0})
	ck(ok(first) and first.report.events.size()==1 and P.checkpoint(s)==before,"transactional first contact")
	var common:float=float(641*50000+787*10000)/1428.0
	ck(near(first.state.actors[0].speed_mm_s,common) and not near(common,roundf(common),0.00001),"fractional velocity retained")
	var uninterrupted:Dictionary=first.state
	var restored:Dictionary=P.restore(P.checkpoint(uninterrupted))
	ck(P.valid(restored) and P.checkpoint(restored)==P.checkpoint(uninterrupted),"binary checkpoint preserves fractional state")
	var continuity:bool=true;var no_extra_impulse:bool=true
	var start_pos:float=absolute(uninterrupted,0)
	var a:float=float(641*4000-787*2000)/1428.0
	for i in range(20):
		var x:Dictionary=P.step(uninterrupted,{7:4000,2:-2000})
		var y:Dictionary=P.step(restored,{2:-2000,7:4000})
		if not ok(x) or not ok(y):
			continuity=false;break
		uninterrupted=x.state;restored=P.restore(P.checkpoint(y.state))
		continuity=continuity and P.checkpoint(uninterrupted)==P.checkpoint(restored)
		no_extra_impulse=no_extra_impulse and x.report.events.is_empty() and x.report.intervals[0].reactions.size()==1
	ck(continuity and uninterrupted.tick==21,"20 ticks checkpoint/replay exact parity")
	ck(no_extra_impulse,"sustained contact not counted as repeated impact")
	ck(near(uninterrupted.actors[0].speed_mm_s,common+a*4.0) and near(absolute(uninterrupted,0),start_pos+common*4.0+0.5*a*16.0,0.00001),"multi-tick analytic motion")
	var release:Dictionary=P.step(uninterrupted,{7:-1000,2:1000})
	ck(ok(release) and release.status=="NO_CONTACT" and release.report.events.is_empty() and release.report.intervals[0].reactions.is_empty(),"changed external forces allow natural release")
	var snap:PackedByteArray=P.checkpoint(uninterrupted)
	ck(P.step(uninterrupted,{7:0}).status=="INVALID_CONTROLS" and P.checkpoint(uninterrupted)==snap,"invalid controls leave state untouched")
	ck(P.step(uninterrupted,{7:0,2:40001}).status=="INVALID_CONTROLS","acceleration bounds")
	var bad:Dictionary=uninterrupted.duplicate(true);bad.actors[0].speed_mm_s+=1.0
	ck(not P.valid(bad) and P.restore(var_to_bytes(bad)).is_empty(),"inconsistent momentum checkpoint rejected")
	bad=uninterrupted.duplicate(true);bad.schema=99
	ck(P.restore(var_to_bytes(bad)).is_empty(),"unknown schema rejected")
	bad=uninterrupted.duplicate(true);bad.actors[1].position_mm=bad.actors[0].position_mm+4999.0
	ck(P.restore(var_to_bytes(bad)).is_empty(),"penetrating checkpoint rejected")
	ck(P.restore(var_to_bytes([1,2,3])).is_empty(),"invalid checkpoint shape rejected")
	var stop:Dictionary=P.initial([actor(1,700,0,0),actor(2,700,6000,20000)],0)
	var stop_bytes:PackedByteArray=P.checkpoint(stop)
	ck(P.step(stop,{1:-1000,2:0}).status=="UNSUPPORTED_SPEED_BOUNDARY" and P.checkpoint(stop)==stop_bytes,"failed physics step transactional")
	var bounce:Dictionary=P.initial([actor(1,700,0,21000),actor(2,700,5000,20000)],750)
	var b1:Dictionary=P.step(bounce,{1:10000,2:-10000})
	var b2:Dictionary=P.step(P.restore(P.checkpoint(b1.state)),{1:10000,2:-10000})
	ck(ok(b1) and ok(b2) and b1.report.events.size()==4 and b2.report.events.size()==8 and near(b2.report.events[-1].time_s,0.08732945919036865,0.000000001),"rebound sequence crosses tick boundary at analytic times")
	ck(near(b2.state.actors[0].speed_mm_s,20500) and near(b2.state.actors[1].speed_mm_s,20500) and near(b2.state.dissipated,175.0),"cross-tick collapse conserves energy and momentum")
	var b3:Dictionary=P.step(b2.state,{1:10000,2:-10000})
	ck(ok(b3) and b3.report.events.is_empty() and near(b3.report.intervals[0].reactions[0].force_n,7000),"next tick continuous reaction without new impulse")
	var far:Array=[actor(1,641,900000000,20000),actor(2,787,900100000,20000)]
	var free:Dictionary=P.initial(far,500)
	var all_free:bool=true
	for i in range(100):
		var r:Dictionary=P.step(free,{1:1,2:1})
		if not ok(r):all_free=false;break
		free=r.state
		all_free=all_free and r.status=="NO_CONTACT"
	ck(all_free and free.tick==100 and near(absolute(free,0),900400200.0,0.00001) and near(free.actors[0].speed_mm_s,20020.0),"100-tick fractional free motion at large origin")
	var full:Array=[];var control:Dictionary={}
	for i in range(24):
		full.append(actor(i,700,5000*i,20000));control[i]=12000-1000*i
	var stress:Dictionary=P.initial(full,0);var stable:bool=true
	for i in range(30):
		var r:Dictionary=P.step(stress,control)
		if not ok(r):stable=false;break
		stress=P.restore(P.checkpoint(r.state))
		stable=stable and r.report.events.is_empty() and r.report.intervals[0].reactions.size()==23
	ck(stable and stress.tick==30 and near(stress.actors[0].speed_mm_s,23000.0),"24-car persistent compression over 30 ticks")
	var cases:int=0;var passed:int=0
	for mr in [641,700,787]:
		for mf in [641,700,787]:
			for e in [0,250,500,1000]:
				var test:Dictionary=P.initial([actor(1,mr,0,30000),actor(2,mf,6000,20000)],e)
				var continued:bool=true
				for i in range(10):
					var r:Dictionary=P.step(test,{1:0,2:0})
					if not ok(r):continued=false;break
					var saved:PackedByteArray=P.checkpoint(r.state)
					test=P.restore(saved)
					continued=continued and P.checkpoint(test)==saved
				cases+=1
				if continued and test.tick==10:passed+=1
	ck(cases==36 and passed==cases,"36 multi-tick checkpoint cases")
	print("HYPER30651_PERSISTENT "+JSON.stringify({"status":"PASS" if failures.is_empty() else "FAIL","checks":checks,"failures":failures,"parameter_cases":cases,"parameter_pass":passed,"scope":"isolated_binary64_cross_tick_checkpoint"}))
	quit(0 if failures.is_empty() else 1)
