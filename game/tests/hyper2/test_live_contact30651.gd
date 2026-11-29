extends SceneTree
const K=preload("res://experimental/hyper2/kernel.gd")
const S=preload("res://experimental/hyper/scenario.gd")
const L=preload("res://experimental/hyper2/contact_live_30651.gd")
const V=preload("res://experimental/apex2/vehicle_dynamics.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func fixture(enabled:bool,gap:int,third:bool=false):
	var scenario:Dictionary=S.create("ITA","Seco",2026)
	scenario.hyper3065_physics=true;scenario.hyper3065_shadow=true
	scenario.hyper_strategy_auto=false;scenario.hyper_errors_enabled=false
	scenario.hyper30651_contact_response=enabled
	scenario.cars=scenario.cars.slice(0,3 if third else 2)
	var k=K.new()
	if not k.initialize(scenario):return null
	for i in range(k.state.cars.size()):
		var car:Dictionary=k.state.cars[i]
		car.dynamics.distance_mm=100000+i*gap
		car.dynamics.distance_remainder=0
		car.dynamics.speed_mm_s=55000-i*15000 if i>0 or gap<10000 else 20000
		if gap>=10000:car.dynamics.speed_mm_s=20000
		car.progress_units=int(int(car.dynamics.distance_mm)*V.LAP_UNITS/int(k.state.lap_length_mm))
		car.laps_done=0;car.racecraft.cooldown_until=1000
		car.mega_30.lateral_mm=0
	return k
func run()->void:
	# Exact independent arithmetic for the drive-limited command with a
	# fractional starting velocity. No impact outcome is used to set drive.
	var request:Dictionary={"settle_energy":true,"advanced":true,"step_ms":200,"old_velocity":20000,"next_speed":20020,"unclamped_speed":20200,"braking":false,"mass_kg":700,"drag_n":200,"rolling_n":100,"engine_n":1000,"proposal_n":1000,"force_n":700,"acceleration_mm_s2":1000}
	var unchanged:PackedByteArray=var_to_bytes(request)
	var limited:Dictionary=V.contact_force_plan(request,20000.5)
	ck(not limited.is_empty() and limited.engine_n==368 and limited.force_n==68 and limited.acceleration_mm_s2==97 and limited.contact_target_limited,"fractional target converted to bounded drive before motion")
	ck(var_to_bytes(request)==unchanged,"target preparation immutable")
	ck(not limited.is_empty() and 20000.5+float(limited.acceleration_mm_s2)*0.2<=20020.0,"free target respected without post-motion clamp")
	var invalid:Dictionary=request.duplicate(true);invalid.braking=true;invalid.next_speed=0
	ck(V.contact_force_plan(invalid,20000.5).is_empty(),"unsupported zero boundary still rejected")
	var free=fixture(true,100000)
	var stable=fixture(false,100000)
	ck(free!=null and stable!=null,"initialized real free race kernels")
	if free!=null and stable!=null:
		ck(free.step_tick() and stable.step_tick(),"free-motion real ticks")
		var projected:Dictionary=free.snapshot();projected.erase(L.KEY)
		ck(var_to_bytes(projected)==var_to_bytes(stable.snapshot()) and var_to_bytes(free.queue.export_state())==var_to_bytes(stable.queue.export_state()),"no contact exact sporting-state parity")
	var exercised_target:bool=false
	for third in [false,true]:
		var k=fixture(true,6000,third)
		ck(k!=null,"initialize actual contact fixture")
		if k==null:continue
		var old:Dictionary=k.snapshot()
		var success:bool=k.step_tick()
		ck(success,"actual contact race tick "+str(third)+" "+str(k.live_contact_error_30651))
		if not success:continue
		var live:Dictionary=k.state[L.KEY]
		ck(live.impacts>0 and live.last.status=="CONTACT","chronological contact actually resolved")
		if live.last.is_empty():continue
		var event:Dictionary=live.last.events[0]
		ck(float(event.time_s)>0.0 and float(event.time_s)<0.2,"impact inside tick, not at end")
		ck(absf(float(live.last.energy_before_j)+float(live.last.external_work_j)-float(live.last.energy_after_j)-float(live.last.dissipated_j))<0.00001,"energy closes")
		ck(absf(float(live.last.momentum_after_kg_mm_s)-float(live.last.momentum_before_kg_mm_s)-float(live.last.external_impulse_kg_mm_s))<0.0001,"momentum closes")
		for i in range(k.state.cars.size()):
			var car:Dictionary=k.state.cars[i];var report:Dictionary=live.last.actors[int(car.id)]
			ck(int(car.dynamics.distance_mm)==int(old.cars[i].dynamics.distance_mm)+int(report.distance_delta_mm) and int(car.dynamics.speed_mm_s)==floori(float(report.speed_mm_s)),"actual car integrated before progress")
			ck(int(car.progress_units)==int(int(car.dynamics.distance_mm)*V.LAP_UNITS/int(k.state.lap_length_mm)),"actual progress accounting")
			ck(not bool(car.dynamics.energy_301.target_limited) and absi(int(car.dynamics.energy_301.residual_j))<=5,"contact work separate from target cap")
		var saved:Dictionary=bytes_to_var(var_to_bytes(k.checkpoint()))
		var restored=K.new()
		ck(restored.restore(saved) and restored.sporting_hash()==k.sporting_hash(),"actual checkpoint restore")
		if restored.initialized:
			var a:bool=k.step_tick();var b:bool=restored.step_tick()
			ck(a and b and k.sporting_hash()==restored.sporting_hash(),"second live tick replay "+str(third)+" "+str(k.live_contact_error_30651))
			if a:
				for car in k.state.cars:
					var ledger:Dictionary=k.state[L.KEY].last.actors[int(car.id)]
					var energy:Dictionary=car.dynamics.energy_301
					ck(bool(energy.target_limited)==bool(ledger.target_limited) and int(energy.applied_n)==int(ledger.drive_n) and absi(int(energy.residual_j))<=5,"second-tick work uses preintegrated drive")
					exercised_target=exercised_target or bool(ledger.target_limited)
	ck(exercised_target,"real second-tick fixture actually exercised a speed target")
	var blocked=fixture(true,1000)
	ck(blocked!=null,"initialize unsupported penetrating geometry")
	if blocked!=null:
		var before:String=blocked.sporting_hash()
		ck(not blocked.step_tick() and blocked.live_contact_error_30651=="INITIAL_PENETRATION" and blocked.sporting_hash()==before,"failed live tick rolls back commands and sporting state")
	print("HYPER30651_LIVE_CONTACT "+JSON.stringify({"checks":checks,"failures":failures,"scope":"real_kernel_controlled_same_corridor_contacts","status":"PASS" if failures.is_empty() else "FAIL"}))
	quit(0 if failures.is_empty() else 1)
