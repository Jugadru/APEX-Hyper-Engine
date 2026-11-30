extends SceneTree
const K=preload("res://experimental/hyper2/kernel.gd")
const S=preload("res://experimental/hyper/scenario.gd")
const L=preload("res://experimental/hyper2/contact_planar_live_30651.gd")
const V=preload("res://experimental/apex2/vehicle_dynamics.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func scenario()->Dictionary:
	var s:Dictionary=S.create("ITA","Seco",2026)
	s.hyper3065_physics=true;s.hyper3065_shadow=true
	s.hyper_strategy_auto=false;s.hyper_errors_enabled=false
	s.hyper30651_contact_response=true;s.hyper30651_planar_response=true
	s.cars=s.cars.slice(0,2)
	return s
func fixture(gap:int,offset:int):
	var k=K.new()
	if not k.initialize(scenario()):return null
	for i in range(2):
		var car:Dictionary=k.state.cars[i]
		car.dynamics.distance_mm=100000+i*gap;car.dynamics.distance_remainder=0
		car.dynamics.speed_mm_s=40000
		car.progress_units=int(int(car.dynamics.distance_mm)*V.LAP_UNITS/int(k.state.lap_length_mm))
		car.laps_done=0;car.racecraft.cooldown_until=1000
		car.racecraft.lane="CENTER"
		car.mega_30.lateral_mm=-offset if i==0 else offset
		car.mega_30.lateral_velocity_mm_s=1000 if i==0 else -1000
	return k
func run()->void:
	var rejected:Dictionary=scenario();rejected.hyper3065_shadow=false
	ck(not K.new().initialize(rejected),"planar flag requires observation-only legacy contact mode")
	var k=fixture(2000,1000)
	ck(k!=null,"initialize actual side-contact race")
	if k!=null:
		var before:Dictionary=k.snapshot()
		var ran:bool=k.step_tick()
		ck(ran,"actual planar race tick "+str(k.live_contact_error_30651))
		if ran:
			var h:Dictionary=k.state[L.KEY].last
			ck(h.status=="CONTACT" and h.events.size()>0,"actual side impulse")
			if not h.events.is_empty():
				var ev:Dictionary=h.events[0]
				ck(float(ev.time_s)>0.0 and float(ev.time_s)<0.2,"impact strictly inside real tick")
				ck(ev.impulses.any(func(edge:Dictionary)->bool:return edge.axis=="vy_mm_s" and float(edge.impulse_ns)>0.0),"nonzero physical lateral impulse")
			ck(absf(float(h.energy_before_j)+float(h.external_work_j)-float(h.energy_after_j)-float(h.dissipated_j))<0.00001,"total planar energy balance")
			ck(absf(float(h.momentum_y_after)-float(h.momentum_y_before)-float(h.external_iy))<0.0001,"lateral momentum balance")
			var work:float=0.0
			for i in range(2):
				var car:Dictionary=k.state.cars[i];var a:Dictionary=h.actors[int(car.id)]
				ck(int(car.mega_30.lateral_mm)==roundi(float(a.y_mm)) and int(car.mega_30.lateral_velocity_mm_s)==roundi(float(a.vy_mm_s)),"physical lateral result authoritative")
				ck(int(car.dynamics.distance_mm)==int(before.cars[i].dynamics.distance_mm)+int(a.distance_delta_mm),"longitudinal commit uses integrated distance")
				ck(int(car.progress_units)==int(int(car.dynamics.distance_mm)*V.LAP_UNITS/int(k.state.lap_length_mm)),"official progress")
				ck(absi(int(car.dynamics.energy_301.residual_j))<=5,"wheel energy remains longitudinal")
				work+=float(a.external_y_work_j)
			ck(absf(work-float(h.actuator_work_j))<0.00001,"separate actuator work")
			var saved:Dictionary=bytes_to_var(var_to_bytes(k.checkpoint()))
			var restored=K.new()
			ck(restored.restore(saved) and restored.sporting_hash()==k.sporting_hash(),"planar binary checkpoint")
			if restored.initialized:
				var a:bool=k.step_tick();var b:bool=restored.step_tick()
				ck(a and b and k.sporting_hash()==restored.sporting_hash(),"second physical side tick replay "+str(k.live_contact_error_30651))
	var blocked=fixture(2000,500)
	ck(blocked!=null,"initialize initial side overlap")
	if blocked!=null:
		var digest:String=blocked.sporting_hash();var queue:PackedByteArray=var_to_bytes(blocked.queue.export_state())
		ck(not blocked.step_tick() and blocked.live_contact_error_30651=="INITIAL_PENETRATION" and blocked.sporting_hash()==digest and var_to_bytes(blocked.queue.export_state())==queue,"planar overlap rejects transactionally")
	print("HYPER30651_LIVE_PLANAR "+JSON.stringify({"checks":checks,"failures":failures,"scope":"real_kernel_opt_in_planar_controlled_track","status":"PASS" if failures.is_empty() else "FAIL"}))
	quit(0 if failures.is_empty() else 1)
