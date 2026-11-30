extends "res://experimental/hyper/kernel.gd"
## Alpha 2. State additions are versioned independently of the legacy Alpha 1.
const Intelligence = preload("res://experimental/hyper2/race_intelligence.gd")
const EVOLUTION_REV := 2
const PHYSICS_REV := 3
const DYNAMICS_REV := 4
const MEGA_REV := 5
const ENERGY_REV := 6
const GEOMETRY_REV := 7
const WET_REV := 8
const TYRE_REV := 9
const RACECRAFT_REV := 10
const CONTROL_REV := 11
const STRATEGY_REV := 12
const SECTOR_REV := 13
const STEWARDS_REV := 14
const WET_RACECRAFT_REV := 15
const CONTACT_REV := 16
const Contact3065=preload("res://experimental/hyper2/contact_3065.gd")
const LiveContact30651=preload("res://experimental/hyper2/contact_live_30651.gd")
const PlanarLive30651=preload("res://experimental/hyper2/contact_planar_live_30651.gd")
var live_contact_error_30651:String=""
var _live_capture_30651:bool=false
var _live_plan_30651:Dictionary={}
var _live_ready_30651:Dictionary={}
const SectorControl = preload("res://experimental/hyper2/sector_control_3062.gd")
const PitStrategy = preload("res://experimental/hyper2/pit_strategy_3061.gd")
const RaceControl = preload("res://experimental/hyper2/race_control_306.gd")
const Style = preload("res://experimental/hyper2/racecraft_305.gd")
const Tyres = preload("res://experimental/hyper2/tyres_304.gd")
const WetDriver3064 = preload("res://experimental/hyper2/wet_racecraft_3064.gd")
const Wet = preload("res://experimental/hyper2/wet_303.gd")
const Geometry = preload("res://experimental/hyper2/geometry_302.gd")
const Energy = preload("res://experimental/hyper2/energy_301.gd")
const Mega = preload("res://experimental/hyper2/mega_30.gd")
const Dynamics = preload("res://experimental/hyper2/dynamics_23.gd")
const Powertrain = preload("res://experimental/hyper2/powertrain_22.gd")
func initialize(scenario: Dictionary) -> bool:
	var live:bool=bool(scenario.get("hyper30651_contact_response",false))
	var planar:bool=bool(scenario.get("hyper30651_planar_response",false))
	if planar and (not live or not bool(scenario.get("hyper3065_shadow",false))):return false
	# E2 controlled-scenario scope; route transitions and automatic pit
	# strategy are not enabled until the topology integration is validated.
	if live and (not bool(scenario.get("hyper3065_physics",false)) or bool(scenario.get("hyper3065_pit_network",false)) or bool(scenario.get("hyper_strategy_auto",true))):return false
	var route:Array=[]
	if bool(scenario.get("hyper302_physics",false)) or bool(scenario.get("hyper303_physics",false)) or bool(scenario.get("hyper304_physics",false)) or bool(scenario.get("hyper305_physics",false)) or bool(scenario.get("hyper306_physics",false)) or bool(scenario.get("hyper3061_physics",false)) or bool(scenario.get("hyper3062_physics",false)) or bool(scenario.get("hyper3063_physics",false)) or bool(scenario.get("hyper3064_physics",false)) or bool(scenario.get("hyper3065_physics",false)):
		route=Geometry.build(scenario.get("geometry_points",[]),int(scenario.get("lap_length_mm",0)))
		if route.is_empty():return false
	if not super.initialize(scenario): return false
	state["hyper_evolution_revision"]=ENERGY_REV if bool(scenario.get("hyper301_physics",false)) else (MEGA_REV if bool(scenario.get("hyper30_physics",false)) else (DYNAMICS_REV if bool(scenario.get("hyper23_physics",false)) else (PHYSICS_REV if bool(scenario.get("hyper22_physics",false)) else EVOLUTION_REV)))
	if not route.is_empty():
		state.hyper_evolution_revision=WET_RACECRAFT_REV if bool(scenario.get("hyper3064_physics",false)) else (STEWARDS_REV if bool(scenario.get("hyper3063_physics",false)) else (SECTOR_REV if bool(scenario.get("hyper3062_physics",false)) else (STRATEGY_REV if bool(scenario.get("hyper3061_physics",false)) else (CONTROL_REV if bool(scenario.get("hyper306_physics",false)) else (RACECRAFT_REV if bool(scenario.get("hyper305_physics",false)) else (TYRE_REV if bool(scenario.get("hyper304_physics",false)) else (WET_REV if bool(scenario.get("hyper303_physics",false)) else GEOMETRY_REV)))))));state.track_profile=route
	if bool(scenario.get("hyper3065_physics",false)):
		state.hyper_evolution_revision=CONTACT_REV
		state[Contact3065.KEY]=Contact3065.initial(not bool(scenario.get("hyper3065_shadow",false)))
		if bool(scenario.get("hyper3065_pit_network",false)):
			if not bool(state[Contact3065.KEY].prevention):return false
			var net:Dictionary=PitRoute3065.build(state.track_profile,int(state.lap_length_mm),str(state.track_code),state.cars)
			if net.is_empty():return false
			state[PitRoute3065.KEY]=PitRoute3065.initial(net)
	if int(state.hyper_evolution_revision)>=WET_REV:state["wet_attack_reasons"]=Wet.counters()
	if int(state.hyper_evolution_revision)>=MEGA_REV:state["mega_control"]=Mega.control()
	if int(state.hyper_evolution_revision)>=CONTROL_REV:state[RaceControl.KEY]=RaceControl.initial()
	if int(state.hyper_evolution_revision)>=STEWARDS_REV:state[Stewards3063.KEY]=Stewards3063.initial()
	state["hyper_errors_enabled"]=bool(scenario.get("hyper_errors_enabled",true))
	var skill_by_name: Dictionary={}
	var historical: Variant=JSON.parse_string(FileAccess.get_file_as_string("res://data/season_2012.json"))
	for t in historical.teams:
		for d in t.drivers: skill_by_name[str(d.name)]=int(d.skill)
	for car in state.cars:
		car["evolution"]=Intelligence.initial(int(state.seed),int(car.id),int(skill_by_name.get(str(car.name),80)))
		if int(state.hyper_evolution_revision)>=PHYSICS_REV: car.dynamics[Powertrain.KEY]=Powertrain.initial()
		if int(state.hyper_evolution_revision)>=DYNAMICS_REV: car.dynamics[Dynamics.KEY]=Dynamics.initial()
		if int(state.hyper_evolution_revision)>=MEGA_REV:
			var spec:Dictionary=scenario.get("hyper_specs",{}).get(str(car.id),{})
			car[Mega.KEY]=Mega.initial(int(spec.get("condition",100)))
		if int(state.hyper_evolution_revision)>=ENERGY_REV:car.dynamics[Energy.KEY]=Energy.initial()
		if int(state.hyper_evolution_revision)>=WET_REV:
			car[Wet.KEY]=Wet.initial(int(car.evolution.skill),car.driver)
			car[Wet.KEY].observed_water=int(state.water_microns);car[Wet.KEY].last_water=int(state.water_microns)
		if int(state.hyper_evolution_revision)>=TYRE_REV:car.dynamics[Tyres.KEY]=Tyres.initial(scenario.get("hyper_specs",{}).get(str(car.id),{}))
		if int(state.hyper_evolution_revision)>=RACECRAFT_REV:car[Style.KEY]=Style.initial(str(car.name),int(car.evolution.skill))
		if int(state.hyper_evolution_revision)>=STRATEGY_REV:car[PitStrategy.KEY]=PitStrategy.initial()
		if int(state.hyper_evolution_revision)>=SECTOR_REV:car[SectorControl.KEY]=SectorControl.initial()
	if live:state[LiveContact30651.KEY]=LiveContact30651.initial()
	if planar:state[PlanarLive30651.KEY]=PlanarLive30651.initial()
	return true
func step_tick() -> bool:
	if not initialized or bool(state.finished) or int(state.tick)>=MAX_TICKS: return false
	var rollback:Dictionary={}
	var saved_queue:Dictionary={}
	var saved_forensics:Dictionary={}
	var saved_wet_audit:Dictionary={}
	var saved_lateral:Dictionary={}
	var saved_pit_field:Array=[]
	live_contact_error_30651=""
	_live_ready_30651={}
	if state.has(LiveContact30651.KEY):
		rollback=state.duplicate(true);saved_queue=queue.export_state().duplicate(true)
		saved_forensics=contact_forensics.duplicate(true);saved_wet_audit=wet_racecraft_audit.duplicate(true)
		saved_lateral=track_lateral_steps_3065.duplicate(true);saved_pit_field=pit_field_3065.duplicate(true)
	var contact_enabled:bool=int(state.hyper_evolution_revision)>=CONTACT_REV
	var contact_before:Dictionary=Contact3065.snapshot(state.cars) if contact_enabled else {}
	if contact_enabled and contact_forensics.has("enabled"):Contact3065.begin_forensics(contact_forensics,state.cars,int(state.mega_control.remaining))
	var mega:bool=int(state.hyper_evolution_revision)>=MEGA_REV
	var old_distances:Dictionary={}
	if mega:
		var control:Dictionary=state.mega_control
		for car in state.cars:
			car[Mega.KEY].neutral=int(control.remaining)>0
			old_distances[int(car.id)]=int(car.dynamics.distance_mm)
	# Frozen physical roster; track neighbours are independent of race classification.
	var old_laps: Dictionary={}; var physical: Array=[]
	for car in state.cars:
		old_laps[int(car.id)]=int(car.laps_done)
		if not car.finished and car.pit_stage=="TRACK": physical.append([posmod(int(car.dynamics.distance_mm),int(state.lap_length_mm)),int(car.id),int(car.dynamics.distance_mm),car])
	physical.sort_custom(func(a: Array,b: Array)->bool: return int(a[1])<int(b[1]) if a[0]==b[0] else int(a[0])<int(b[0]))
	for i in range(physical.size()):
		var own: Array=physical[i]; var car: Dictionary=own[3]; var e: Dictionary=car.evolution
		var front_gap: int=int(state.lap_length_mm); var blue: bool=false
		if physical.size()>1:
			var front: Array=physical[(i+1)%physical.size()]
			front_gap=posmod(int(front[0])-int(own[0]),int(state.lap_length_mm))
			blue=front_gap<50000 and int(own[2])-int(front[2])>int(state.lap_length_mm)/2
		e.traffic_ticks=int(e.traffic_ticks)+1 if front_gap<45000 else 0
		e.blue_ticks=int(e.blue_ticks)+1 if blue else 0
		e.cooldown=maxi(0,int(e.cooldown)-1)
		if int(e.error_left)>0: continue
		if int(e.recovery_ticks)>0: e.recovery_ticks=int(e.recovery_ticks)-1; continue
		if not bool(state.hyper_errors_enabled) or int(state.tick)<120 or int(e.cooldown)>0 or car.progress_units<0: continue
		var radius: int=int(state.track_profile[Vehicle._profile_index(state.track_profile,int(own[0]))].radius_mm)
		if int(state.hyper_evolution_revision)>=GEOMETRY_REV:radius=Geometry.radius_at(state.track_profile,int(state.lap_length_mm),int(own[0]))
		var probability: float=Intelligence.risk(car,int(state.water_microns),radius,front_gap)*0.2
		if car.has(Wet.KEY):probability=clampf(probability*Wet.risk_multiplier(car[Wet.KEY],int(state.water_microns)),0.0,0.0009)
		if int(state.hyper_evolution_revision)>=WET_RACECRAFT_REV:probability=WetDriver3064.driver_probability(probability,car,int(state.water_microns))
		var next_tick: int=int(state.tick)+1
		var occurred:bool=probability>0.0 and Intelligence.sample(int(state.seed),int(car.id),next_tick,1,1)<probability
		if car.has(Wet.KEY) and wet_racecraft_audit.has("enabled"):
			WetDriver3064.record_risk(wet_racecraft_audit,car,int(state.water_microns),probability,occurred)
		if occurred:
			e.error_kind=Intelligence.choose_kind(radius,int(state.water_microns),Intelligence.sample(int(state.seed),int(car.id),next_tick,1,2))
			var severity: float=Intelligence.sample(int(state.seed),int(car.id),next_tick,1,3)
			e.error_total=10+int(severity*18.0)+(25 if e.error_kind=="SPIN" else 0); e.error_left=e.error_total; e.error_ref_speed=int(car.dynamics.speed_mm_s); e.error_count=int(e.error_count)+1; e.cooldown=100
			car.driver.confidence=maxi(0,int(car.driver.confidence)-40)
			_event("hyper_driver_error",int(car.id),{"kind":str(e.error_kind)})
	var advanced: bool=super.step_tick()
	if not advanced or not live_contact_error_30651.is_empty():
		if not rollback.is_empty():
			state=rollback
			queue.restore_state(saved_queue)
			contact_forensics=saved_forensics;wet_racecraft_audit=saved_wet_audit
			track_lateral_steps_3065=saved_lateral;pit_field_3065=saved_pit_field
			_live_ready_30651={};_live_capture_30651=false;_live_plan_30651={}
		return false
	_live_ready_30651={}
	for car in state.cars:
		var e: Dictionary=car.evolution
		if int(car.laps_done)>int(old_laps[int(car.id)]):
			var duration: int=int(state.tick)-int(e.last_cross_tick)
			e.last_cross_tick=int(state.tick); e.last_lap_ticks=duration
			if int(e.best_lap_ticks)==0 or duration<int(e.best_lap_ticks): e.best_lap_ticks=duration
			e.lap_times.append(duration)
		if int(e.error_left)>0:
			if car.pit_stage!="TRACK" or car.finished:
				e.error_left=0; e.recovery_ticks=0; _event("hyper_error_interrupted",int(car.id),{"kind":str(e.error_kind)})
			else:
				e.error_left=int(e.error_left)-1
				if int(e.error_left)==0:
					e.recovery_ticks=25; _event("hyper_error_recovered",int(car.id),{"kind":str(e.error_kind)})
	if mega:
		if int(state.mega_control.remaining)>0:
			state.mega_control.remaining=int(state.mega_control.remaining)-1
			if int(state.mega_control.remaining)==0:_event("mega_green",-1)
		for car in state.cars:
			var x:Dictionary=car[Mega.KEY]
			var evo:Dictionary=car.evolution
			var d:Dictionary=car.dynamics
			if int(evo.error_count)>int(x.seen_errors):
				x.seen_errors=int(evo.error_count)
				var severity:int=Mega.incident(x,str(evo.error_kind))
				if severity>0:
					_event("mega_damage",int(car.id),{"damage":int(x.damage),"kind":str(evo.error_kind)})
					state.mega_control.incidents=int(state.mega_control.incidents)+1
					if severity>=85 and int(state.mega_control.remaining)==0:
						state.mega_control.remaining=Mega.CONTROL_TICKS;state.mega_control.deployments=int(state.mega_control.deployments)+1
						_event("mega_virtual_sc",-1)
			if int(car.hyper.pit_count)>int(x.seen_stops):
				x.seen_stops=int(car.hyper.pit_count)
				if int(x.damage)>0:
					x.damage=maxi(0,int(x.damage)-40)
					_event("mega_repair",int(car.id),{"damage":int(x.damage)})
			if not car.finished and car.pit_stage=="TRACK":
				Mega.condition_tick(x,int(d.distance_mm)-int(old_distances[int(car.id)]),str(car.pace)=="Atacar")
				var grip:Dictionary=d[Dynamics.KEY]
				if state.has(PlanarLive30651.KEY):Mega.attitude(x,int(grip.accel_mm_s2),int(grip.lateral_demand_n),int(grip.grip_n))
				else:Mega.lane(x,str(car.racecraft.lane),int(grip.accel_mm_s2),int(grip.lateral_demand_n),int(grip.grip_n),int(track_lateral_steps_3065.get(int(car.id),9999)))
				if bool(x.failure) and int(d.speed_mm_s)<=1000:
					car.finished=true;car.hyper.retired=true;car.hyper.finish_tick=int(state.tick)
					car.hyper.drs_active=false;car.hyper.drs_armed=[]
					_event("mega_mechanical_retirement",int(car.id))
					continue
				var radio:String=Mega.radio_kind(car)
				if not radio.is_empty() and radio!=str(x.radio_kind) and int(state.tick)-int(x.radio_tick)>=Mega.RADIO_COOLDOWN:
					x.radio_kind=radio;x.radio_tick=int(state.tick)
					_event("mega_radio",int(car.id),{"kind":radio})
				elif radio.is_empty():x.radio_kind=""
		if not bool(state.finished) and state.cars.all(func(actor:Dictionary)->bool:return bool(actor.finished)):
			state.finished=true;_event("race_finished",-1)
	if contact_enabled:
		Contact3065.observe(state[Contact3065.KEY],contact_before,Contact3065.snapshot(state.cars),int(state.lap_length_mm),int(state.tick),contact_forensics)
		if contact_forensics.has("enabled"):Contact3065.finish_forensics(contact_forensics,state.cars,int(state.tick))
	return true

# Audit-only candidate must reproduce every legacy state byte after normalization.
func contact_projected_hash()->String:
	if int(state.get("hyper_evolution_revision",0))!=CONTACT_REV:return sporting_hash()
	var projected:Dictionary=state.duplicate(true)
	projected.erase(Contact3065.KEY);projected.hyper_evolution_revision=WET_RACECRAFT_REV
	var ctx:HashingContext=HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(var_to_bytes(canonical({"state":projected,"queue":queue.export_state()})))
	return ctx.finish().hex_encode()

func _weather_next()->void:
	super._weather_next()
	if int(state.get("hyper_evolution_revision",0))>=WET_REV:
		for car in state.cars:
			if not car.finished:Wet.update(car[Wet.KEY],int(state.water_microns))
## Actual race tick hook, after command settlement and before car movement.
## Capture the existing wrappers' prepared force plans on private cars so
## aero, wake, KERS, driver error and tyre logic are not reimplemented.
func _prepare_motion_batch()->bool:
	if not state.has(LiveContact30651.KEY):return true
	var entries:Array=[]
	for car in state.cars:
		if bool(car.finished):continue
		if str(car.pit_stage)!="TRACK" or int(car.pit_requested_lap)>0 or int(car.progress_units)<=0:
			live_contact_error_30651="UNSUPPORTED_GRID_OR_PIT_TRANSITION";return false
	# The driver brain's observation belongs to the frozen, command-settled
	# grid; its orders are queued for future ticks as on the normal path.
	if (int(state.tick)-1)%DECISION_TICKS==0 and int(state.brain_last_cycle_tick)!=int(state.tick):_evaluate_grid()
	for car in state.cars:
		if bool(car.finished):continue
		var copy:Dictionary=car.duplicate(true)
		_live_capture_30651=true;_live_plan_30651={}
		_advance_reference_car(copy,int(copy.progress_units))
		_live_capture_30651=false
		if _live_plan_30651.is_empty():
			live_contact_error_30651="MISSING_MOTION_PLAN";return false
		entries.append({"id":int(car.id),"distance_mm":int(car.dynamics.distance_mm),"distance_remainder":int(car.dynamics.distance_remainder),"speed_mm_s":int(car.dynamics.speed_mm_s),"lateral_mm":int(car.mega_30.lateral_mm),"lateral_step_mm":Contact3065.desired_step(car),"lateral_velocity_mm_s":int(car.mega_30.lateral_velocity_mm_s),"lateral_goal_mm":int({"LEFT":-2200,"RIGHT":2200}.get(str(car.racecraft.lane),0)),"plan":_live_plan_30651})
	_live_plan_30651={}
	var planar:bool=state.has(PlanarLive30651.KEY)
	var key:String=PlanarLive30651.KEY if planar else LiveContact30651.KEY
	var result:Dictionary=PlanarLive30651.solve(entries,state[key],int(state.lap_length_mm),int(state.tick)) if planar else LiveContact30651.solve(entries,state[key],int(state.lap_length_mm),int(state.tick))
	if result.status=="FREE":return true
	if result.status!="PASS":
		live_contact_error_30651=str(result.status);return false
	_live_ready_30651=result.settled
	state[key]=result.state
	return true

func _advance_vehicle_motion(car:Dictionary)->void:
	if _live_capture_30651:
		_live_plan_30651=Vehicle.prepare_motion(car,state.track_profile,int(state.lap_length_mm),int(state.water_microns),STEP_MS)
		return
	var id:int=int(car.id)
	if not _live_ready_30651.has(id):
		super._advance_vehicle_motion(car);return
	var prepared:Dictionary=_live_ready_30651[id]
	if not Vehicle.commit_contact_motion(car,state.track_profile,int(state.lap_length_mm),int(state.ambient_centi),prepared.plan.duplicate(true),prepared.result):
		live_contact_error_30651="CONTACT_SETTLEMENT_FAILURE";return
	if state.has(PlanarLive30651.KEY):
		car.mega_30.lateral_mm=roundi(float(prepared.result.y_mm))
		car.mega_30.lateral_velocity_mm_s=roundi(float(prepared.result.vy_mm_s))

func _advance_reference_car(car: Dictionary,previous: int) -> void:
	var e: Dictionary=car.evolution
	if int(state.tick)<=int(e.reaction_ticks) and int(car.progress_units)<=0: return
	var old_cap: int=int(car.traffic_speed_cap_mm_s)
	var wet_setup:int=int(car.hyper.setup_wet);var old_drag:int=int(car.dynamics.drag_milli)
	var water:int=int(state.water_microns)
	car.dynamics.drag_milli=old_drag+int(25*wet_setup/1000)
	car["hyper_setup_grip_permille"]=1000+int(wet_setup*(50*water/6000-20)/1000)
	if int(e.error_left)>0:
		# Apply a target-speed constraint, not a teleport or direct progress change.
		var target: int=maxi(12000,int(float(e.error_ref_speed)*Intelligence.speed_fraction(e)))
		car.traffic_speed_cap_mm_s=mini(old_cap,target)
	var original_power:int=int(car.dynamics.wheel_power_w)
	var original_downforce:int=int(car.dynamics.downforce_milli)
	if car.has(Mega.KEY):
		var x:Dictionary=car[Mega.KEY]
		car.dynamics.wheel_power_w=original_power*(1000-int(x.damage)/4)/1000
		car.dynamics.downforce_milli=original_downforce*(1000-int(x.damage)/3)/1000
		if bool(x.neutral):car.traffic_speed_cap_mm_s=mini(int(car.traffic_speed_cap_mm_s),Mega.CONTROL_CAP)
		if bool(x.failure):
			car.dynamics.wheel_power_w=0;car.hyper.kers_j=0;car.traffic_speed_cap_mm_s=0
	super._advance_reference_car(car,previous)
	car.dynamics.wheel_power_w=original_power;car.dynamics.downforce_milli=original_downforce
	car.traffic_speed_cap_mm_s=old_cap
	car.dynamics.drag_milli=old_drag;car.erase("hyper_setup_grip_permille")
func _apply_command(command:Dictionary)->Dictionary:
	if str(command.type)=="set_auto":
		var car:Dictionary=_lookup_car(int(command.car_id))
		if str(command.source)!="Manual" or car.is_empty() or car.finished:return {"ok":false,"reason":"control_unavailable"}
		car.driver.control_mode="AUTO"
		_event("hyper_auto_restored",int(car.id))
		return {"ok":true,"reason":"automatic_pace_restored"}
	return super._apply_command(command)
func strategy_report(id: int) -> Dictionary:
	var car: Dictionary=_lookup_car(id)
	if car.is_empty(): return {}
	var report:Dictionary={"diagnosis":Intelligence.diagnosis(car,int(state.water_microns)),"protected":int(car.pit_requested_lap)>0,"cases":Intelligence.rejoin(car,state.cars,int(car.reference_lap_ms)/STEP_MS,int(state.hyper_pit_transit)+SERVICE_TICKS,int(state.race_laps))}
	if car.has(Mega.KEY):report["ranked"]=Mega.strategy(car,report.cases)
	return report
func restore(data: Dictionary) -> bool:
	var candidate: Variant=data.get("state",null)
	if not candidate is Dictionary or int(candidate.get("hyper_evolution_revision",0)) not in [EVOLUTION_REV,PHYSICS_REV,DYNAMICS_REV,MEGA_REV,ENERGY_REV,GEOMETRY_REV,WET_REV,TYRE_REV,RACECRAFT_REV,CONTROL_REV,STRATEGY_REV,SECTOR_REV,STEWARDS_REV,WET_RACECRAFT_REV,CONTACT_REV] or typeof(candidate.get("hyper_errors_enabled"))!=TYPE_BOOL: return false
	if int(candidate.hyper_evolution_revision)>=GEOMETRY_REV:
		if not Geometry.valid(candidate.get("track_profile"),int(candidate.get("lap_length_mm",0))):return false
	elif candidate.get("track_profile") is Array:
		for segment in candidate.track_profile:
			if segment is Dictionary and segment.has("curvature"):return false
	if int(candidate.hyper_evolution_revision)>=MEGA_REV:
		if not Mega.valid_control(candidate.get("mega_control")):return false
	elif candidate.has("mega_control"):return false
	if int(candidate.hyper_evolution_revision)>=WET_REV:
		if not Wet.valid_counters(candidate.get("wet_attack_reasons")):return false
	elif candidate.has("wet_attack_reasons"):return false
	if int(candidate.hyper_evolution_revision)>=CONTROL_REV:
		if not candidate.get("cars") is Array or not RaceControl.valid(candidate.get(RaceControl.KEY),candidate.cars):return false
		var monitor:Dictionary=candidate[RaceControl.KEY]
		var remaining:int=int(candidate.mega_control.remaining)
		var deployments:int=int(candidate.mega_control.deployments)
		# Deployment is announced after motion; the monitor begins on the next tick.
		var awaiting_first:bool=remaining==Mega.CONTROL_TICKS
		if int(monitor.deployments)!=deployments-(1 if awaiting_first else 0):return false
		if int(monitor.total_ticks)!=deployments*Mega.CONTROL_TICKS-remaining:return false
		if (monitor.phase=="VSC")!=(remaining>0 and not awaiting_first):return false
	elif candidate.has(RaceControl.KEY):return false
	for car in candidate.get("cars",[]):
		if not car is Dictionary or not car.get("evolution") is Dictionary: return false
		if not car.get("dynamics") is Dictionary: return false
		if int(candidate.hyper_evolution_revision)>=PHYSICS_REV:
			if not Powertrain.valid(car.dynamics.get(Powertrain.KEY)): return false
		elif car.dynamics.has(Powertrain.KEY): return false
		if int(candidate.hyper_evolution_revision)>=DYNAMICS_REV:
			if not Dynamics.valid(car.dynamics.get(Dynamics.KEY)): return false
		elif car.dynamics.has(Dynamics.KEY): return false
		if int(candidate.hyper_evolution_revision)>=MEGA_REV:
			if not Mega.valid(car.get(Mega.KEY)):return false
			var condition:Dictionary=car[Mega.KEY]
			if not car.get("hyper") is Dictionary:return false
			if int(condition.seen_errors)!=int(car.evolution.get("error_count",-1)) or int(condition.seen_stops)!=int(car.hyper.get("pit_count",-1)) or int(condition.radio_tick)>int(candidate.get("tick",-1)):return false
			if bool(condition.failure)!=(int(condition.health)==0):return false
		elif car.has(Mega.KEY):return false
		if int(candidate.hyper_evolution_revision)>=ENERGY_REV:
			if not Energy.valid(car.dynamics.get(Energy.KEY)):return false
		elif car.dynamics.has(Energy.KEY):return false
		if int(candidate.hyper_evolution_revision)>=WET_REV:
			if not Wet.valid(car.get(Wet.KEY)):return false
		elif car.has(Wet.KEY):return false
		if int(candidate.hyper_evolution_revision)>=TYRE_REV:
			if not Tyres.valid(car.dynamics.get(Tyres.KEY)):return false
		elif car.dynamics.has(Tyres.KEY):return false
		if int(candidate.hyper_evolution_revision)>=RACECRAFT_REV:
			if not Style.valid(car.get(Style.KEY)):return false
		elif car.has(Style.KEY):return false
		if int(candidate.hyper_evolution_revision)>=STRATEGY_REV:
			if not PitStrategy.valid(car.get(PitStrategy.KEY)) or int(car[PitStrategy.KEY].last_tick)>int(candidate.tick):return false
		elif car.has(PitStrategy.KEY):return false
		if int(candidate.hyper_evolution_revision)>=SECTOR_REV:
			if not SectorControl.valid(car.get(SectorControl.KEY),int(candidate.lap_length_mm),int(candidate.tick),int(candidate.mega_control.deployments)):return false
		elif car.has(SectorControl.KEY):return false
		var e: Dictionary=car.evolution
		if not e.has_all(["skill","reaction_ticks","error_kind","error_left","error_total","error_ref_speed","error_count","recovery_ticks","cooldown","last_cross_tick","last_lap_ticks","best_lap_ticks","lap_times","traffic_ticks","blue_ticks","last_radio_tick"]): return false
		for key in ["skill","reaction_ticks","error_left","error_total","error_ref_speed","error_count","recovery_ticks","cooldown","last_cross_tick","last_lap_ticks","best_lap_ticks","traffic_ticks","blue_ticks"]:
			if typeof(e[key])!=TYPE_INT or int(e[key])<0: return false
		if int(e.skill)>100 or int(e.reaction_ticks)>3 or int(e.error_left)>int(e.error_total) or int(e.error_total)>60 or int(e.last_cross_tick)>int(candidate.tick) or not e.lap_times is Array or e.lap_times.size()!=int(car.laps_done): return false
		if str(e.error_kind)!="" and not str(e.error_kind) in Intelligence.KINDS: return false
		if int(e.error_left)>0 and str(e.error_kind)=="": return false
		for time in e.lap_times:
			if typeof(time)!=TYPE_INT or int(time)<=0: return false
	if int(candidate.hyper_evolution_revision)>=STEWARDS_REV:
		if not Stewards3063.valid(candidate.get(Stewards3063.KEY),candidate.cars,int(candidate.tick),int(candidate.mega_control.deployments)):return false
	elif candidate.has(Stewards3063.KEY):return false
	if int(candidate.hyper_evolution_revision)>=CONTACT_REV:
		if not Contact3065.valid(candidate.get(Contact3065.KEY),candidate.cars,int(candidate.tick)):return false
	elif candidate.has(Contact3065.KEY):return false
	if candidate.has(LiveContact30651.KEY):
		if int(candidate.hyper_evolution_revision)!=CONTACT_REV or candidate.has(PitRoute3065.KEY) or bool(candidate.hyper_strategy_auto) or not LiveContact30651.valid(candidate[LiveContact30651.KEY],candidate.cars,int(candidate.tick)):return false
	if candidate.has(PlanarLive30651.KEY):
		if not candidate.has(LiveContact30651.KEY) or bool(candidate[Contact3065.KEY].prevention) or not PlanarLive30651.valid(candidate[PlanarLive30651.KEY],candidate.cars,int(candidate.tick)):return false
	if candidate.has(PitRoute3065.KEY):
		if int(candidate.hyper_evolution_revision)!=CONTACT_REV or not bool(candidate[Contact3065.KEY].prevention) or not PitRoute3065.valid(candidate[PitRoute3065.KEY],candidate.track_profile,int(candidate.lap_length_mm),str(candidate.track_code),candidate.cars,int(candidate.tick)):return false
	else:
		for car in candidate.cars:
			if car.has(PitRoute3065.ACTOR):return false
	return super.restore(data)
