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
func fixture(enabled:bool,gap:int,third:bool=false,field_size:int=0):
	var scenario:Dictionary=S.create("ITA","Seco",2026)
	scenario.hyper3065_physics=true;scenario.hyper3065_shadow=true
	scenario.hyper_strategy_auto=false;scenario.hyper_errors_enabled=false
	scenario.hyper30651_contact_response=enabled
	scenario.cars=scenario.cars.slice(0,field_size if field_size>0 else (3 if third else 2))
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
	# Two simultaneous but independent contacts in distinct physical lanes.
	var multi=fixture(true,6000,false,4)
	ck(multi!=null,"initialize four-car independent corridors")
	if multi!=null:
		for i in range(4):
			var car:Dictionary=multi.state.cars[i]
			car.dynamics.distance_mm=100000+(i%2)*6000
			car.dynamics.speed_mm_s=55000 if i%2==0 else 40000
			car.progress_units=int(int(car.dynamics.distance_mm)*V.LAP_UNITS/int(multi.state.lap_length_mm))
			car.racecraft.lane="LEFT" if i<2 else "RIGHT"
			car.mega_30.lateral_mm=-2200 if i<2 else 2200
		var ran:bool=multi.step_tick()
		ck(ran,"actual independent corridor tick "+str(multi.live_contact_error_30651))
		if ran:
			var history:Dictionary=multi.state[L.KEY].last
			ck(history.get("events",[]).size()==2,"two independent contact events")
			if history.get("events",[]).size()==2:
				var e0:Dictionary=history.events[0];var e1:Dictionary=history.events[1]
				ck(float(e0.time_s)<=float(e1.time_s) and int(e0.lateral_mm)!=int(e1.lateral_mm),"global chronological ordering across disjoint corridors")
				for event in history.events:
					for pool in event.pools:
						for member in pool.members:
							var car:Dictionary=multi._lookup_car(int(member.id))
							ck(int(car.mega_30.lateral_mm)==int(event.lateral_mm),"no impulse across disjoint corridors")
			var copy=K.new()
			ck(copy.restore(bytes_to_var(var_to_bytes(multi.checkpoint()))) and copy.sporting_hash()==multi.sporting_hash(),"multicorridor checkpoint")
	# Across the physical start/finish seam, actors can be on different
	# sporting laps. The collision must use the short cyclic gap.
	var seam=fixture(true,6000)
	ck(seam!=null,"initialize cyclic topology fixture")
	if seam!=null:
		var lap:int=int(seam.state.lap_length_mm)
		var rear:Dictionary=seam.state.cars[0];var front:Dictionary=seam.state.cars[1]
		rear.dynamics.distance_mm=lap-3000;front.dynamics.distance_mm=2*lap+3000
		rear.dynamics.speed_mm_s=45000;front.dynamics.speed_mm_s=30000
		front.laps_done=2;front.evolution.lap_times=[200,200]
		front.evolution.last_cross_tick=0
		for car in seam.state.cars:car.progress_units=int(int(car.dynamics.distance_mm)*V.LAP_UNITS/lap)
		var before_rear:int=int(rear.dynamics.distance_mm);var before_front:int=int(front.dynamics.distance_mm)
		var ran:bool=seam.step_tick()
		ck(ran,"actual cyclic contact "+str(seam.live_contact_error_30651))
		if ran:
			var h:Dictionary=seam.state[L.KEY].last
			ck(h.get("events",[]).size()>0,"physical contact across seam and sporting laps")
			ck(int(rear.dynamics.distance_mm)>before_rear and int(front.dynamics.distance_mm)>before_front and int(front.dynamics.distance_mm)-int(rear.dynamics.distance_mm)>lap,"absolute sporting distances not normalized")
			ck(int(rear.laps_done)==1 and int(front.laps_done)==2 and rear.evolution.lap_times.size()==1,"official lap accounting after contact")
	# Overlapping distinct lateral corridors are not a solved 2-D graph.
	var ambiguous=fixture(true,6000)
	if ambiguous!=null:
		ambiguous.state.cars[1].mega_30.lateral_mm=1000
		var before:String=ambiguous.sporting_hash()
		ck(not ambiguous.step_tick() and ambiguous.sporting_hash()==before,"unsupported lateral motion remains transactional")
	# Independent geometry certificate, including the physical lap seam.
	var pa:Dictionary={"distance_mm":100000,"lateral_mm":-2200,"lateral_step_mm":280}
	var pb:Dictionary={"distance_mm":106000,"lateral_mm":2200,"lateral_step_mm":-280}
	ck(L.independent_pair(pa,pb,5000000),"opposing translations remain laterally clear")
	pb.lateral_mm=-200;pb.lateral_step_mm=-280
	ck(not L.independent_pair(pa,pb,5000000),"swept lateral overlap cannot be split")
	pb.distance_mm=200000
	ck(L.independent_pair(pa,pb,5000000),"longitudinally distant crossing paths are independent")
	pa.distance_mm=4997000;pb.distance_mm=5003000
	ck(not L.independent_pair(pa,pb,5000000),"seam cannot hide possible lateral collision")
	# Two cars with a common nonzero lateral velocity have no relative
	# lateral work or lateral impulse; resolve their longitudinal contact.
	var parallel=fixture(true,6000)
	ck(parallel!=null,"initialize parallel lateral contact")
	if parallel!=null:
		for car in parallel.state.cars:
			car.racecraft.lane="LEFT";car.mega_30.lateral_mm=-1000
		var ran:bool=parallel.step_tick()
		ck(ran,"actual parallel moving contact "+str(parallel.live_contact_error_30651))
		if ran:
			var h:Dictionary=parallel.state[L.KEY].last
			ck(h.get("events",[]).size()>0,"parallel moving cars really contact")
			if not h.get("events",[]).is_empty():
				var ev:Dictionary=h.events[0]
				ck(int(ev.lateral_step_mm)==-280 and absf(float(ev.lateral_at_contact_mm)-(-1000.0-280.0*float(ev.time_s)/0.2))<0.000001,"event carries interpolated lateral coordinate")
			for car in parallel.state.cars:
				ck(int(car.mega_30.lateral_mm)==-1280 and int(car.mega_30.lateral_velocity_mm_s)==-1400,"existing lateral motion remains authoritative")
			var restored=K.new()
			ck(restored.restore(bytes_to_var(var_to_bytes(parallel.checkpoint()))) and restored.sporting_hash()==parallel.sporting_hash(),"moving corridor checkpoint")
			if restored.initialized:
				var a:bool=parallel.step_tick();var b:bool=restored.step_tick()
				ck(a and b and parallel.sporting_hash()==restored.sporting_hash(),"moving corridor second tick replay "+str(parallel.live_contact_error_30651))
	# A safe lane change must not change stable physics or create a contact.
	var moving=fixture(true,100000);var reference=fixture(false,100000)
	ck(moving!=null and reference!=null,"initialize separated moving paths")
	if moving!=null and reference!=null:
		for k in [moving,reference]:
			k.state.cars[0].racecraft.lane="LEFT";k.state.cars[1].racecraft.lane="RIGHT"
			k.state.cars[0].mega_30.lateral_mm=0;k.state.cars[1].mega_30.lateral_mm=0
		ck(moving.step_tick() and reference.step_tick(),"safe independent moving paths advance")
		var projected:Dictionary=moving.snapshot();projected.erase(L.KEY)
		ck(var_to_bytes(projected)==var_to_bytes(reference.snapshot()) and moving.state[L.KEY].impacts==0,"safe lateral motion byte parity")
	print("HYPER30651_LIVE_CONTACT "+JSON.stringify({"checks":checks,"failures":failures,"scope":"real_kernel_controlled_same_corridor_contacts","status":"PASS" if failures.is_empty() else "FAIL"}))
	quit(0 if failures.is_empty() else 1)
