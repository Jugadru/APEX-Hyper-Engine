extends SceneTree
const M=preload("res://experimental/hyper2/contact_planar_multi_30651.gd")
const P=preload("res://experimental/hyper2/contact_planar_30651.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func actor(id:int,m:int,x:float,y:float,vx:float,vy:float)->Dictionary:
	return {"id":id,"mass_kg":m,"x_mm":x,"y_mm":y,"vx_mm_s":vx,"vy_mm_s":vy}
func chain(ma:int,mb:int,mc:int,axis:String,reverse:bool)->Array:
	var rows:Array=[]
	for i in range(3):
		var s:int=2-i if reverse else i
		rows.append(actor(i+1,[ma,mb,mc][i],6000.0*s if axis=="X" else 0.0,2000.0*s if axis=="Y" else 0.0,50000.0-10000.0*s if axis=="X" else 40000.0,1000.0-1000.0*s if axis=="Y" else 0.0))
	return rows
func run()->void:
	var two:Array=[actor(1,700,0,-1000,40000,1400),actor(2,700,0,1000,40000,-1400)]
	var h:Dictionary=M.step(two);var pair:Dictionary=P.step(two[0],two[1])
	ck(h.status=="CONTACT" and pair.status=="CONTACT","two-body equivalence")
	if h.status=="CONTACT" and pair.status=="CONTACT":
		ck(absf(float(h.dissipated_j)-float(pair.dissipated_j))<0.00001 and absf(float(h.events[0].time_s)-float(pair.time_s))<0.000000000001,"pair time and energy equivalent")
		for i in range(2):
			for key in ["x_mm","y_mm","vx_mm_s","vy_mm_s"]:
				ck(absf(float(h.actors[i][key])-float(pair.actors[i][key]))<0.000001,"pair trajectory equivalent "+key)
	var mixed:Array=[actor(1,700,0,0,45000,0),actor(2,700,6000,0,35000,0),actor(3,700,8000,1900,35000,-1000)]
	var immutable:PackedByteArray=var_to_bytes(mixed)
	h=M.step(mixed)
	ck(h.status=="CONTACT","orthogonal simultaneous graph "+str(h.status))
	if h.status=="CONTACT":
		ck(h.events.size()==1 and h.events[0].impulses.size()==2,"one event with two orthogonal constraints")
		ck(absf(float(h.events[0].time_s)-0.1)<0.000000000001,"simultaneous exact chronology")
		ck(absf(float(h.actors[1].vx_mm_s)-40000.0)<0.000001 and absf(float(h.actors[1].vy_mm_s)+500.0)<0.000001,"middle actor receives both impulses")
		ck(absf(float(h.dissipated_j)-17675.0)<0.00001,"orthogonal analytic loss")
	ck(var_to_bytes(mixed)==immutable,"input immutable")
	var perm:Array=[mixed[2],mixed[0],mixed[1]]
	ck(var_to_bytes(M.step(perm))==var_to_bytes(h),"canonical replay independent of input order")
	var serial:Array=[actor(1,700,0,0,50000,0),actor(2,700,6000,0,40000,0),actor(3,700,11500,0,40000,0)]
	h=M.step(serial)
	ck(h.status=="CONTACT","sequential collision graph "+str(h.status))
	if h.status=="CONTACT":
		ck(h.events.size()==2 and absf(float(h.events[0].time_s)-0.1)<0.000000000001 and absf(float(h.events[-1].time_s)-0.2)<0.000000000001,"two chronological events including endpoint")
		ck(absf(float(h.actors[2].vx_mm_s)-130000.0/3.0)<0.000001,"late impact propagates through touching chain")
	var full:Array=[]
	for i in range(24):full.append(actor(i,700,i*5000.0,0,60000.0-i*1000.0,0))
	h=M.step(full)
	ck(h.status=="CONTACT","24 actor simultaneous component "+str(h.status))
	if h.status=="CONTACT":
		ck(h.events.size()==1 and h.events[0].impulses.size()==23,"all 23 constraints active")
		for a in h.actors:ck(absf(float(a.vx_mm_s)-48500.0)<0.000001,"24 actor analytic common speed")
		ck(float(h.max_kkt_residual_mm_s)<=M.KKT,"24 actor KKT certificate")
	var separated:Array=[actor(1,700,0,0,40000,0),actor(2,700,0,2200,40000,0),actor(3,700,6000,0,40000,0)]
	ck(M.step(separated).status=="NO_CONTACT","no spurious impulses")
	ck(M.step([actor(1,700,0,0,40000,0),actor(2,700,0,1799,40000,0)]).status=="INITIAL_PENETRATION","reject overlap")
	ck(M.step([actor(1,700,0,0,45000,1000),actor(2,700,6000,2000,35000,-1000)]).status=="UNSUPPORTED_CORNER_NORMAL","corner ambiguity explicit")
	var cases:int=0;var passed:int=0;var max_energy:float=0.0;var max_p:float=0.0;var max_residual:float=0.0
	for ma in [641,700,787]:
		for mb in [641,700,787]:
			for mc in [641,700,787]:
				for axis in ["X","Y"]:
					for reverse in [false,true]:
						var rows:Array=chain(ma,mb,mc,axis,reverse)
						var out:Dictionary=M.step(rows);var ok:bool=out.status=="CONTACT"
						if ok:
							var key:String="vx_mm_s" if axis=="X" else "vy_mm_s"
							var target:float=(ma*float(rows[0][key])+mb*float(rows[1][key])+mc*float(rows[2][key]))/(ma+mb+mc)
							var expected_loss:float=0.0
							for a in rows:expected_loss+=0.5*int(a.mass_kg)*pow((float(a[key])-target)/1000.0,2)
							for a in out.actors:ok=ok and absf(float(a[key])-target)<0.000001
							var err:float=absf(float(out.initial.energy)-float(out.final.energy)-float(out.dissipated_j))
							var pe:float=maxf(absf(float(out.initial.px)-float(out.final.px)),absf(float(out.initial.py)-float(out.final.py)))
							max_energy=maxf(max_energy,err);max_p=maxf(max_p,pe);max_residual=maxf(max_residual,float(out.max_kkt_residual_mm_s))
							ok=ok and out.events.size()==1 and absf(float(out.events[0].time_s)-(0.1 if axis=="X" else 0.2))<0.000000000001 and absf(float(out.dissipated_j)-expected_loss)<0.00001 and err<=0.00001 and pe<=0.0001 and float(out.max_kkt_residual_mm_s)<=M.KKT
							rows.reverse();ok=ok and var_to_bytes(out)==var_to_bytes(M.step(rows))
						cases+=1
						if ok:passed+=1
						else:failures.append("matrix "+str([ma,mb,mc,axis,reverse,out.status]))
	ck(cases==108 and passed==cases,"complete simultaneous matrix")
	print("HYPER30651_PLANAR_MULTI "+JSON.stringify({"checks":checks,"parameter_cases":cases,"parameter_pass":passed,"max_energy_error_j":max_energy,"max_momentum_error_kg_mm_s":max_p,"max_kkt_residual_mm_s":max_residual,"failures":failures,"scope":"isolated_binary64_planar_inelastic_multibody","status":"PASS" if failures.is_empty() else "FAIL"}))
	quit(0 if failures.is_empty() else 1)
