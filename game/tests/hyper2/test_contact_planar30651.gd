extends SceneTree
const P=preload("res://experimental/hyper2/contact_planar_30651.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func actor(id:int,m:int,x:float,y:float,vx:float,vy:float)->Dictionary:
	return {"id":id,"mass_kg":m,"x_mm":x,"y_mm":y,"vx_mm_s":vx,"vy_mm_s":vy}
func run()->void:
	var a:Dictionary=actor(1,700,0,-1000,40000,1400)
	var b:Dictionary=actor(2,700,0,1000,40000,-1400)
	var before:PackedByteArray=var_to_bytes([a,b])
	var h:Dictionary=P.step(a,b)
	ck(h.status=="CONTACT","side contact exists")
	if h.status=="CONTACT":
		ck(absf(float(h.time_s)-200.0/2800.0)<0.000000000001,"exact swept side impact time")
		ck(h.normal_x==0.0 and h.normal_y==1.0,"side normal")
		ck(absf(float(h.impulse_ns)-980.0)<0.000001,"analytic lateral impulse")
		ck(absf(float(h.dissipated_j)-1372.0)<0.000001,"analytic lateral energy loss")
		ck(h.actors[0].vx_mm_s==40000.0 and h.actors[1].vx_mm_s==40000.0,"tangent velocities unchanged")
		ck(absf(float(h.actors[0].vy_mm_s))<0.000001 and absf(float(h.actors[1].vy_mm_s))<0.000001,"inelastic lateral convergence")
		ck(absf(float(h.normal_end_gap_mm)-1800.0)<0.000001,"remaining tick no penetration")
	ck(var_to_bytes([a,b])==before,"input immutable")
	ck(var_to_bytes(P.step(b,a))==var_to_bytes(h),"canonical identity order")
	var no:Dictionary=P.step(a,actor(2,700,0,2200,40000,-1400))
	ck(no.status=="NO_CONTACT","nearby side miss")
	no=P.step(a,actor(2,700,6000,1000,40000,-1400))
	ck(no.status=="NO_CONTACT","longitudinal separation")
	var touch:Dictionary=P.step(actor(1,700,0,0,40000,0),actor(2,700,0,1800,40000,0))
	ck(touch.status=="TANGENT_TOUCH" and touch.impulses==0,"resting touch no impulse")
	ck(P.step(actor(1,700,0,0,40000,0),actor(2,700,0,1799,40000,0)).status=="INITIAL_PENETRATION","reject overlap")
	var corner:Dictionary=P.step(actor(1,700,0,0,45000,1000),actor(2,700,6000,2000,35000,-1000))
	ck(corner.status=="UNSUPPORTED_CORNER_NORMAL","simultaneous corner ambiguity explicit")
	var graze:Dictionary=P.step(actor(1,700,0,0,45000,0),actor(2,700,6000,1800,35000,0))
	ck(graze.status=="TANGENT_TOUCH" and graze.impulses==0,"corner graze not impact")
	var end:Dictionary=P.step(actor(1,700,0,-1100,40000,1000),actor(2,700,0,1100,40000,-1000))
	ck(end.status=="CONTACT" and absf(float(end.time_s)-0.2)<0.000000000001,"impact at tick endpoint")
	ck(P.step(a,a).status=="INVALID_INPUT","duplicate actor rejected")
	ck(P.step(a,b,1001).status=="INVALID_INPUT","invalid restitution rejected")
	var cases:int=0;var passed:int=0;var max_energy:float=0.0;var max_p:float=0.0
	for ma in [641,700,787]:
		for mb in [641,700,787]:
			for e in [0,250,500,1000]:
				for axis in ["X","Y"]:
					for direction in [-1,1]:
						var one:Dictionary
						var two:Dictionary
						if axis=="X":
							one=actor(10,ma,0,0,40000+direction*5000,100)
							two=actor(20,mb,direction*6000,0,40000-direction*5000,100)
						else:
							one=actor(10,ma,0,0,40000,direction*1000)
							two=actor(20,mb,0,direction*2000,40000,-direction*1000)
						var out:Dictionary=P.step(one,two,e)
						var ok:bool=out.status=="CONTACT"
						if ok:
							var err:float=absf(float(out.energy_before_j)-float(out.energy_after_j)-float(out.dissipated_j))
							var pe:float=maxf(absf(float(out.momentum_x_before_kg_mm_s)-float(out.momentum_x_after_kg_mm_s)),absf(float(out.momentum_y_before_kg_mm_s)-float(out.momentum_y_after_kg_mm_s)))
							max_energy=maxf(max_energy,err);max_p=maxf(max_p,pe)
							var expected_loss:float=0.5*float(ma)*mb/(ma+mb)*pow(10.0 if axis=="X" else 2.0,2)*(1.0-pow(float(e)/1000.0,2))
							ok=err<=0.00001 and pe<=0.0001 and absf(float(out.time_s)-0.1)<0.000000000001 and absf(float(out.dissipated_j)-expected_loss)<0.00001 and float(out.normal_end_gap_mm)>=(5000.0 if axis=="X" else 1800.0)-0.000001
							ok=ok and (out.normal_x==float(direction) and out.normal_y==0.0 if axis=="X" else out.normal_y==float(direction) and out.normal_x==0.0)
							ok=ok and var_to_bytes(out)==var_to_bytes(P.step(two,one,e))
						cases+=1
						if ok:passed+=1
						else:failures.append("matrix "+str([ma,mb,e,axis,direction, out.status]))
	ck(cases==144 and passed==cases,"complete planar parameter matrix")
	print("HYPER30651_PLANAR "+JSON.stringify({"checks":checks,"parameter_cases":cases,"parameter_pass":passed,"max_energy_error_j":max_energy,"max_momentum_error_kg_mm_s":max_p,"failures":failures,"scope":"isolated_binary64_planar_frictionless_pair","status":"PASS" if failures.is_empty() else "FAIL"}))
	quit(0 if failures.is_empty() else 1)
