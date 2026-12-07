extends SceneTree
## E: exercise the real Vehicle.advance calculation boundary, not a second solver.
const K=preload("res://experimental/hyper2/kernel.gd")
const S=preload("res://experimental/hyper/scenario.gd")
const V=preload("res://experimental/apex2/vehicle_dynamics.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func run()->void:
	var cases:int=0
	for revision in [2,6,16]:
		for climate in ["Seco","Chuva intensa"]:
			var scenario:Dictionary=S.create("ITA",climate,2026)
			if revision==6:scenario.hyper301_physics=true
			elif revision==16:scenario.hyper3065_physics=true
			var k=K.new()
			var initialized:bool=k.initialize(scenario)
			ck(initialized,"initialize "+str(revision)+" "+climate)
			if not initialized:continue
			ck(int(k.state.hyper_evolution_revision)==revision,"requested physics revision")
			var profile:Array=k.state.track_profile
			var profile_bytes:PackedByteArray=var_to_bytes(profile)
			var lap:int=int(k.state.lap_length_mm)
			var water:int=int(k.state.water_microns)
			var ambient:int=int(k.state.ambient_centi)
			for speed in [0,20000,70000]:
				for cap in [15000,106000]:
					var source:Dictionary=k.state.cars[0].duplicate(true)
					source.dynamics.distance_mm=100000
					source.dynamics.distance_remainder=937
					source.dynamics.speed_mm_s=speed
					source.progress_units=int(100000*V.LAP_UNITS/lap)
					source.traffic_speed_cap_mm_s=cap
					var before:PackedByteArray=var_to_bytes(source)
					var label:String=str([revision,climate,speed,cap])
					var plan:Dictionary=V.prepare_motion(source,profile,lap,water)
					ck(var_to_bytes(source)==before,"prepare is read-only "+label)
					var accel:int=int(int(plan.force_n)*1000/int(plan.mass_kg))
					ck(int(plan.acceleration_mm_s2)==accel and int(plan.unclamped_speed)==speed+int(accel*V.STEP_MS/1000),"force/acceleration contract "+label)
					var explicit:Dictionary=source.duplicate(true)
					var wrapper:Dictionary=source.duplicate(true)
					V.commit_free_motion(explicit,profile,lap,ambient,plan)
					V.advance(wrapper,profile,lap,water,ambient)
					ck(var_to_bytes(explicit)==var_to_bytes(wrapper),"explicit free settlement equals live wrapper "+label)
					var numerator:int=int((speed+int(explicit.dynamics.speed_mm_s))*V.STEP_MS/2)+937
					var expected_distance:int=100000+int(numerator/1000)
					ck(int(explicit.dynamics.distance_mm)==expected_distance and int(explicit.dynamics.distance_remainder)==posmod(numerator,1000) and int(explicit.progress_units)==int(expected_distance*V.LAP_UNITS/lap),"integrated travel and progress "+label)
					ck(var_to_bytes(source)==before,"settlement on copy does not change prepared source "+label)
					cases+=1
			ck(var_to_bytes(profile)==profile_bytes,"track profile immutable")
	ck(cases==36,"full fixture matrix")
	print("HYPER30651_MOTION_BOUNDARY "+JSON.stringify({"checks":checks,"parameter_cases":cases,"failures":failures,"scope":"real_vehicle_free_motion_boundary_no_active_contact","status":"PASS" if failures.is_empty() else "FAIL"}))
	quit(0 if failures.is_empty() else 1)
