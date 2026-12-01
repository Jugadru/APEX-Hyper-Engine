extends SceneTree
const K=preload("res://experimental/hyper2/kernel.gd")
const S=preload("res://experimental/hyper/scenario.gd")
const L=preload("res://experimental/hyper2/contact_planar_live_30651.gd")
const V=preload("res://experimental/apex2/vehicle_dynamics.gd")
const T=preload("res://experimental/hyper2/tyres_304.gd")
const F=preload("res://experimental/hyper2/contact_planar_forced_30651.gd")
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
func grip_plan()->Dictionary:
	var wheels:Dictionary=T.initial()
	wheels.front_grip_n=5000;wheels.rear_grip_n=5000
	T.allocate(wheels,6000,8000)
	return {"mass_kg":700,"wheel_state":wheels,"engine_n":4000,"brake_force":0,"braking":false}

# Explicit high-capacity wheel fixtures for the earlier synthetic
# longitudinal tests; no missing-wheel fallback in the live solver.
func synthetic_wheels()->Dictionary:
	var wheels:Dictionary=T.initial()
	wheels.front_grip_n=10000;wheels.rear_grip_n=10000
	T.allocate(wheels,0,10000)
	return wheels

func check_grip()->void:
	var plan:Dictionary=grip_plan()
	var before:PackedByteArray=var_to_bytes(plan)
	var b:Dictionary=T.maneuver_budget(plan,4000.0)
	ck(not b.is_empty() and b.front_spare_n==2000 and b.rear_spare_n==0 and b.force_n==2000 and b.limited,"RWD and corner reserve share friction circle")
	ck(var_to_bytes(plan)==before,"grip preparation immutable")
	var mirror:Dictionary=T.maneuver_budget(plan,-4000.0)
	ck(not mirror.is_empty() and mirror.force_n==-2000 and mirror.front_maneuver_n==2000,"signed direction symmetry")
	ck(T.maneuver_budget(plan,0.0).force_n==0,"zero maneuver requests no force")
	plan.braking=true;plan.brake_force=6000
	b=T.maneuver_budget(plan,4000.0)
	ck(not b.is_empty() and b.front_long_n==3360 and b.rear_long_n==2640 and b.front_spare_n==702 and b.rear_spare_n==1246 and b.force_n==1948,"independent braking allocation arithmetic")
	plan.brake_force=10000
	ck(T.maneuver_budget(plan,4000.0).is_empty(),"invalid braking rejected")
	ck(T.maneuver_budget(grip_plan(),INF).is_empty(),"nonfinite request rejected")
	plan=grip_plan();b=T.maneuver_budget(plan,4000.0)
	# Integrate signed work using the existing physical solver.
	for vy in [0.0,-1000.0]:
		var rows:Array=[{"id":1,"mass_kg":700,"x_mm":0.0,"y_mm":0.0,"vx_mm_s":40000.0,"vy_mm_s":vy,"free_ax_mm_s2":0.0,"free_ay_mm_s2":b.accel_mm_s2},{"id":2,"mass_kg":700,"x_mm":100000.0,"y_mm":0.0,"vx_mm_s":40000.0,"vy_mm_s":0.0,"free_ax_mm_s2":0.0,"free_ay_mm_s2":0.0}]
		var h:Dictionary=F.step(rows,false,true,true,true)
		ck(h.status=="NO_CONTACT","grip-bounded physical trajectory "+str(h.status))
		if h.status=="NO_CONTACT":
			var dy:float=vy*0.2+0.5*float(b.accel_mm_s2)*0.2*0.2
			var work:float=float(h.ledger[1].external_y_work_j)
			ck(absf(float(h.actors[0].y_mm)-dy)<0.000001 and T.maneuver_work(b,dy,work),"integrated free lateral work matches force")
			ck(work>0.0 if vy==0.0 else work<0.0,"signed lateral work")
			ck(not T.maneuver_work(b,dy,work+1.0),"altered lateral work rejected")
	# Real four-wheel plans sampled without mutating the race kernel.
	var k=fixture(100000,0)
	ck(k!=null,"initialize real tyre budget fixture")
	if k!=null:
		for water in [0,2500,8000]:
			for speed in [20000,40000,70000]:
				for braking in [false,true]:
					var car:Dictionary=k.state.cars[0].duplicate(true)
					car.dynamics.speed_mm_s=speed
					car.traffic_speed_cap_mm_s=speed-1000 if braking else V.MAX_V_MM_S
					var saved:PackedByteArray=var_to_bytes(car)
					var prepared:Dictionary=V.prepare_motion(car,k.state.track_profile,int(k.state.lap_length_mm),water)
					var grip:Dictionary=T.maneuver_budget(prepared,7000.0)
					ck(not grip.is_empty(),"real prepared axle budget "+str([water,speed,braking]))
					ck(var_to_bytes(car)==saved,"real grip preparation immutable")
					if not grip.is_empty():
						var front_y:int=int(grip.front_corner_n)+int(grip.front_maneuver_n)
						var rear_y:int=int(grip.rear_corner_n)+int(grip.rear_maneuver_n)
						ck(int(grip.front_long_n)*int(grip.front_long_n)+front_y*front_y<=int(grip.front_grip_n)*int(grip.front_grip_n) and int(grip.rear_long_n)*int(grip.rear_long_n)+rear_y*rear_y<=int(grip.rear_grip_n)*int(grip.rear_grip_n),"real axle circle certificate")

# E4C3B: actual race kernel, not a prepared-plan surrogate.
# Freeze existing lane commitments, disable automatic strategy and
# driver error injection. No commands alter a car after initialization.
func persistent_fixture(n:int,weather:String):
	var s:Dictionary=S.create("ITA",weather,2026,"Ferrari",false)
	s.hyper3065_physics=true;s.hyper3065_shadow=true
	s.hyper_strategy_auto=false;s.hyper_errors_enabled=false
	s.hyper30651_contact_response=true;s.hyper30651_planar_response=true
	if s.cars.size()<n:return null
	s.cars=s.cars.slice(0,n)
	var k=K.new()
	if not k.initialize(s):return null
	for i in range(n):
		var car:Dictionary=k.state.cars[i]
		var pair:int=i/2
		car.dynamics.distance_mm=100000+pair*300000+(i%2)*2000
		car.dynamics.distance_remainder=0
		car.dynamics.speed_mm_s=40000
		car.progress_units=int(int(car.dynamics.distance_mm)*V.LAP_UNITS/int(k.state.lap_length_mm))
		car.laps_done=0;car.racecraft.cooldown_until=1000
		car.racecraft.lane="CENTER"
		car.mega_30.lateral_mm=-1000 if i%2==0 else 1000
		car.mega_30.lateral_velocity_mm_s=1000 if i%2==0 else -1000
	return k

func check_persistent_kernel()->Dictionary:
	var cases:int=0;var passed:int=0;var total_ticks:int=0
	var total_impacts:int=0;var total_reaction_ticks:int=0
	for n in [3,24]:
		for weather in ["Seco","Chuva intensa"]:
			cases+=1
			var label:String=str([n,weather])
			var k=persistent_fixture(n,weather)
			ck(k!=null,"persistent actual roster "+label)
			if k==null:continue
			var twin=K.new()
			var restored:bool=twin.restore(bytes_to_var(var_to_bytes(k.checkpoint())))
			ck(restored and twin.sporting_hash()==k.sporting_hash(),"persistent initial checkpoint "+label)
			if not restored:continue
			var completed:int=0;var impacts:int=0;var reaction_ticks:int=0
			var cumulative_input:float=0.0;var cumulative_removed:float=0.0;var cumulative_loss:float=0.0
			var ok:bool=true
			for j in range(30):
				var old:Dictionary=k.snapshot()
				var old_live:Dictionary=old[L.KEY]
				var advanced:bool=k.step_tick()
				var replayed:bool=twin.step_tick()
				if not advanced or not replayed:
					failures.append("persistent tick rejected "+label+" tick "+str(j+1)+" "+str(k.live_contact_error_30651)+" / "+str(twin.live_contact_error_30651))
					ok=false;break
				completed+=1;total_ticks+=1
				var live:Dictionary=k.state[L.KEY];var h:Dictionary=live.last
				var parity:bool=k.sporting_hash()==twin.sporting_hash() and var_to_bytes(k.queue.export_state())==var_to_bytes(twin.queue.export_state()) and var_to_bytes(live)==var_to_bytes(twin.state[L.KEY])
				var audit:bool=L.valid(live,k.state.cars,int(k.state.tick)) and h.actors.size()==n and L.motion_valid(h)
				var physical:bool=true;var reaction:bool=false
				var last_time:float=-1.0
				for event in h.events:
					physical=physical and float(event.time_s)>=last_time and float(event.time_s)>=0.0 and float(event.time_s)<=0.2
					last_time=float(event.time_s)
					for impulse in event.impulses:
						if float(impulse.impulse_ns)>0.0:impacts+=1
				for interval in h.intervals:
					reaction=reaction or not interval.reactions.is_empty()
				if reaction:reaction_ticks+=1
				for i in range(n):
					var car:Dictionary=k.state.cars[i];var prev:Dictionary=old.cars[i];var id:int=int(car.id)
					var a:Dictionary=h.actors[id];var now:Dictionary=live.actors[id]
					var saved:Dictionary=old_live.actors.get(id,{})
					var xf:float=float(saved.get("position_fraction_mm",float(prev.dynamics.distance_remainder)/1000.0))
					var vf:float=float(saved.get("speed_fraction_mm_s",0.0))
					var dx:float=float(int(car.dynamics.distance_mm)-int(prev.dynamics.distance_mm))+float(now.position_fraction_mm)-xf
					physical=physical and absf(dx-float(a.travel_mm))<0.000001
					physical=physical and absf(float(a.start_speed_mm_s)-float(prev.dynamics.speed_mm_s)-vf)<0.000001
					physical=physical and absf(float(a.speed_mm_s)-float(car.dynamics.speed_mm_s)-float(now.speed_fraction_mm_s))<0.000001
					physical=physical and absf(float(a.start_y_mm)-float(saved.get("y_mm",float(prev.mega_30.lateral_mm))))<0.000001
					physical=physical and absf(float(a.start_vy_mm_s)-float(saved.get("vy_mm_s",float(prev.mega_30.lateral_velocity_mm_s))))<0.000001
					physical=physical and int(car.progress_units)==int(int(car.dynamics.distance_mm)*V.LAP_UNITS/int(k.state.lap_length_mm))
					physical=physical and absi(int(car.dynamics.energy_301.residual_j))<=5 and float(a.v8_exact_j)<=int(a.v8_budget_j)+0.000001 and float(a.kers_exact_j)<=int(a.kers_budget_j)+0.000001
					physical=physical and T.maneuver_exchange(a.maneuver_budget,float(a.y_mm)-float(a.start_y_mm),a)
					var sample:Dictionary=L.sample_motion(h,id,0.2)
					physical=physical and not sample.is_empty() and absf(float(sample.distance_mm)-float(car.dynamics.distance_mm)-float(now.position_fraction_mm))<0.000001 and absf(float(sample.y_mm)-float(now.y_mm))<0.000001
				cumulative_input+=float(h.maneuver_input_j);cumulative_removed+=float(h.maneuver_removed_j);cumulative_loss+=float(h.dissipated_j)
				var exchange:Dictionary=live.maneuver_exchange
				var energy:bool=absf(float(exchange.input_j)-cumulative_input)<0.00001 and absf(float(exchange.removed_j)-cumulative_removed)<0.00001 and absf(float(live.dissipated_j)-cumulative_loss)<0.00001
				energy=energy and absf(float(h.energy_before_j)+float(h.external_work_j)-float(h.energy_after_j)-float(h.dissipated_j))<0.00001
				energy=energy and absf(float(h.momentum_x_after)-float(h.momentum_x_before)-float(h.external_ix))<0.0001 and absf(float(h.momentum_y_after)-float(h.momentum_y_before)-float(h.external_iy))<0.0001
				if not parity or not audit or not physical or not energy:
					failures.append("persistent certificate "+label+" tick "+str(j+1)+" "+str([parity,audit,physical,energy]))
					ok=false;break
				if j in [0,9,19,29]:
					var resumed=K.new()
					if not resumed.restore(bytes_to_var(var_to_bytes(k.checkpoint()))) or resumed.sporting_hash()!=k.sporting_hash():
						failures.append("persistent binary restore "+label+" tick "+str(j+1));ok=false;break
					twin=resumed
			ck(completed==30 and ok,"30 real consecutive ticks "+label+" completed "+str(completed))
			ck(impacts>0,"nonzero real car-to-car impulse "+label)
			ck(reaction_ticks>=2,"persistent car-to-car reaction over multiple ticks "+label)
			total_impacts+=impacts;total_reaction_ticks+=reaction_ticks
			if completed==30 and ok and impacts>0 and reaction_ticks>=2:passed+=1
	ck(cases==4 and passed==cases and total_ticks==120,"complete live persistence matrix")
	return {"cases":cases,"passed":passed,"ticks":total_ticks,"impulses":total_impacts,"reaction_ticks":total_reaction_ticks}

func run()->void:
	check_grip()
	var persistence:Dictionary=check_persistent_kernel()
	# Exact independent source-bound arithmetic, including all-V8,
	# all-KERS, split, zero-energy and unchanged braking commands.
	var req:Dictionary={"mass_kg":700,"engine_n":2000,"share":0,"v8_budget":1000,"kers_budget":0,"braking":false,"drag_n":200,"rolling_n":100,"force_n":1700,"acceleration_mm_s2":2428}
	var original:PackedByteArray=var_to_bytes(req)
	var limited:Dictionary=L.budget_force_plan(req,10000)
	ck(not limited.is_empty() and limited.engine_n==100 and limited.force_n==-200 and limited.acceleration_mm_s2==-285 and limited.contact_budget_limited and limited.contact_power_limited,"V8 limit computed before integration")
	ck(var_to_bytes(req)==original,"budget preparation immutable")
	req.share=1000;req.kers_budget=1500
	limited=L.budget_force_plan(req,10000)
	ck(limited.engine_n==150,"KERS-only budget")
	req.share=500;req.v8_budget=1000;req.kers_budget=500
	limited=L.budget_force_plan(req,10000)
	ck(limited.engine_n==100,"mixed source tighter bound")
	req.kers_budget=0
	ck(L.budget_force_plan(req,10000).engine_n==0,"no work without source budget")
	req.braking=true
	limited=L.budget_force_plan(req,10000)
	ck(limited.engine_n==req.engine_n and limited.force_n==req.force_n and not limited.contact_budget_limited,"braking command unaffected")
	ck(L.budget_force_plan(req,0).is_empty(),"invalid travel bound rejected")
	var upper:int=L.travel_upper([{"vx_mm_s":50000.0,"free_ax_mm_s2":1000},{"vx_mm_s":40000.0,"free_ax_mm_s2":4000}])
	ck(upper==10081,"maximum field speed and acceleration travel envelope")
	ck(L.travel_upper([{"vx_mm_s":106000.0,"free_ax_mm_s2":40000}])==21201,"hard maximum speed envelope")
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
				var trace_before:PackedByteArray=var_to_bytes(h)
				var id:int=int(k.state.cars[0].id);var t:float=float(ev.time_s)
				var prior:Dictionary=L.sample_motion(h,id,t-0.000001);var at:Dictionary=L.sample_motion(h,id,t)
				ck(not prior.is_empty() and not at.is_empty() and absf(float(at.y_mm)-float(prior.y_mm))<0.002 and absf(float(at.vy_mm_s)-float(prior.vy_mm_s))>1.0,"visual collision velocity changes at event without teleport")
				ck(var_to_bytes(h)==trace_before,"visual sampling is read only")
			ck(absf(float(h.energy_before_j)+float(h.external_work_j)-float(h.energy_after_j)-float(h.dissipated_j))<0.00001,"total planar energy balance")
			ck(absf(float(h.momentum_y_after)-float(h.momentum_y_before)-float(h.external_iy))<0.0001,"lateral momentum balance")
			var work:float=0.0
			for i in range(2):
				var car:Dictionary=k.state.cars[i];var a:Dictionary=h.actors[int(car.id)]
				ck(int(car.mega_30.lateral_mm)==roundi(float(a.y_mm)) and int(car.mega_30.lateral_velocity_mm_s)==roundi(float(a.vy_mm_s)),"physical lateral result authoritative")
				ck(int(car.dynamics.distance_mm)==int(before.cars[i].dynamics.distance_mm)+int(a.distance_delta_mm),"longitudinal commit uses integrated distance")
				ck(int(car.progress_units)==int(int(car.dynamics.distance_mm)*V.LAP_UNITS/int(k.state.lap_length_mm)),"official progress")
				ck(absi(int(car.dynamics.energy_301.residual_j))<=5,"wheel energy remains longitudinal")
				ck(float(a.travel_mm)<=int(a.budget_upper_mm) and float(a.v8_exact_j)<=int(a.v8_budget_j)+0.000001 and float(a.kers_exact_j)<=int(a.kers_budget_j)+0.000001,"actual integrated work inside pre-motion source bounds")
				ck(int(car.dynamics.energy_301.applied_n)==int(a.drive_n),"budgeted drive committed to wheel ledger")
				var grip:Dictionary=a.maneuver_budget
				var fy:int=int(grip.front_corner_n)+int(grip.front_maneuver_n)
				var ry:int=int(grip.rear_corner_n)+int(grip.rear_maneuver_n)
				ck(int(grip.front_long_n)*int(grip.front_long_n)+fy*fy<=int(grip.front_grip_n)*int(grip.front_grip_n) and int(grip.rear_long_n)*int(grip.rear_long_n)+ry*ry<=int(grip.rear_grip_n)*int(grip.rear_grip_n),"actual live axle force certificate")
				ck(T.maneuver_work(grip,float(a.y_mm)-float(a.start_y_mm),float(a.external_y_work_j)),"actual live signed lateral work")
				ck(int(grip.rear_long_n)==int(car.dynamics.tyres_304.applied_drive_n)+ceili(float(car.dynamics.tyres_304.applied_brake_n)*(1000-int(car.dynamics.tyres_304.brake_bias))/1000.0),"actual final longitudinal force reserved")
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
	# A faster rear vehicle can accelerate a slower front vehicle by
	# contact. Synthetic prepared real-plan fields isolate the budget
	# contract: the front's original 8 m free-motion budget is insufficient
	# for the collision path unless drive is limited before the event.
	var entries:Array=[]
	for i in range(2):
		var v:int=55000 if i==0 else 40000
		var drive:int=0 if i==0 else 125
		var plan:Dictionary={"settle_energy":true,"advanced":true,"step_ms":200,"old_velocity":v,"next_speed":v,"unclamped_speed":v,"braking":false,"mass_kg":700,"drag_n":0,"rolling_n":0,"engine_n":drive,"proposal_n":drive,"force_n":drive,"acceleration_mm_s2":int(drive*1000/700),"share":0,"v8_budget":1000,"kers_budget":0,"brake_force":0,"wheel_state":synthetic_wheels()}
		entries.append({"id":i,"distance_mm":100000+i*6000,"distance_remainder":0,"speed_mm_s":v,"lateral_mm":0,"lateral_velocity_mm_s":0,"lateral_goal_mm":0,"plan":plan})
	var solved:Dictionary=L.solve(entries,L.initial(),5000000,1)
	ck(solved.status=="PASS","controlled collision source budget adaptation "+str(solved.status))
	if solved.status=="PASS":
		var h:Dictionary=solved.state.last
		var front:Dictionary=h.actors[1]
		ck(h.status=="CONTACT" and h.events.size()>0,"controlled longitudinal impulse occurred")
		ck(float(front.travel_mm)>8000.0 and float(front.travel_mm)*125.0/1000.0>1000.0,"uncorrected drive would exceed energy budget")
		ck(bool(front.budget_limited) and int(front.drive_n)<125 and float(front.v8_exact_j)<=1000.0,"source adaptation prevents real collision overspend")
	# Real kernel lateral domain event, starting inside the limit with
	# outward velocity. Driver command is frozen before the physical tick.
	var wall=fixture(100000,0)
	ck(wall!=null,"initialize real boundary race")
	if wall!=null:
		var car:Dictionary=wall.state.cars[0]
		car.mega_30.lateral_mm=2150;car.mega_30.lateral_velocity_mm_s=1000
		car.racecraft.lane="RIGHT"
		wall.state.cars[1].mega_30.lateral_velocity_mm_s=0
		var ran:bool=wall.step_tick()
		ck(ran,"real lateral boundary tick "+str(wall.live_contact_error_30651))
		if ran:
			var h:Dictionary=wall.state[L.KEY].last
			var a:Dictionary=h.actors[int(car.id)]
			ck(h.events.any(func(e:Dictionary)->bool:return not e.get("wall_impulses",[]).is_empty() and float(e.time_s)>0.0 and float(e.time_s)<0.2),"actual within-tick boundary impact")
			ck(float(h.wall_iy_ns)<0.0 and float(h.wall_impact_work_j)<0.0,"actual wall impulse and loss")
			ck(absf(float(a.max_y_mm)-2200.0)<0.000001 and absf(float(a.y_mm))<=2200.0 and int(car.mega_30.lateral_mm)==roundi(float(a.y_mm)),"actual bounded lateral trajectory")
			ck(absf(float(h.momentum_y_after)-float(h.momentum_y_before)-float(h.external_iy))<0.0001,"actual external lateral impulse balance")
			ck(L.valid(wall.state[L.KEY],wall.state.cars,int(wall.state.tick)),"boundary checkpoint audit")
			var bad:Dictionary=wall.state[L.KEY].duplicate(true);bad.last.wall_iy_ns+=1.0
			ck(not L.valid(bad,wall.state.cars,int(wall.state.tick)),"tampered wall impulse rejected")
			ck(h.has_all(["lateral_limit_work_j","lateral_limit_iy_ns","lateral_limit_hits"]),"lateral speed audit recorded in live kernel")
			bad=wall.state[L.KEY].duplicate(true);bad.last.lateral_limit_iy_ns+=1.0
			ck(not L.valid(bad,wall.state.cars,int(wall.state.tick)),"tampered lateral speed impulse rejected")
			bad=wall.state[L.KEY].duplicate(true);bad.last.actors[int(car.id)].maneuver_budget.force_n+=1
			ck(not L.valid(bad,wall.state.cars,int(wall.state.tick)),"tampered grip force rejected")
			bad=wall.state[L.KEY].duplicate(true);bad.last.maneuver_work_upper_j+=1.0
			ck(not L.valid(bad,wall.state.cars,int(wall.state.tick)),"tampered grip work envelope rejected")
			ck(h.has_all(["maneuver_input_j","maneuver_removed_j"]) and wall.state[L.KEY].has("maneuver_exchange"),"live gross energy audit")
			ck(absf(float(h.maneuver_input_j)-float(h.maneuver_removed_j)-float(h.actuator_work_j))<0.00001,"live gross energy closure")
			bad=wall.state[L.KEY].duplicate(true);bad.last.actors[int(car.id)].lateral_input_j+=1.0
			ck(not L.valid(bad,wall.state.cars,int(wall.state.tick)),"tampered actor gross work rejected")
			bad=wall.state[L.KEY].duplicate(true);bad.maneuver_exchange.removed_j+=1.0
			ck(not L.valid(bad,wall.state.cars,int(wall.state.tick)),"tampered cumulative exchange rejected")
			var replay=K.new()
			ck(replay.restore(bytes_to_var(var_to_bytes(wall.checkpoint()))) and replay.sporting_hash()==wall.sporting_hash(),"real boundary checkpoint restore")
			if replay.initialized:
				var first:bool=wall.step_tick();var second:bool=replay.step_tick()
				ck(first and second and wall.sporting_hash()==replay.sporting_hash(),"real boundary next tick replay "+str(wall.live_contact_error_30651))
				if first and second:
					var sum:Dictionary=wall.state[L.KEY].maneuver_exchange
					var latest:Dictionary=wall.state[L.KEY].last
					ck(absf(float(sum.input_j)-float(h.maneuver_input_j)-float(latest.maneuver_input_j))<0.00001 and absf(float(sum.removed_j)-float(h.maneuver_removed_j)-float(latest.maneuver_removed_j))<0.00001,"two-tick gross totals")
	# Independent real-plan settlement contract at both hard endpoints.
	# These prepared plans are controlled fixtures, not a full race stop.
	var endpoint:Array=[]
	for i in range(2):
		var stop:bool=i==0
		var v:int=1000 if stop else 105900
		var drive:int=0 if stop else 700
		var brake:int=7000 if stop else 0
		var plan:Dictionary={"settle_energy":true,"advanced":true,"step_ms":200,"old_velocity":v,"next_speed":0 if stop else 106000,"unclamped_speed":-1000 if stop else 106100,"braking":stop,"mass_kg":700,"drag_n":0,"rolling_n":0,"engine_n":drive,"proposal_n":drive,"force_n":drive-brake,"acceleration_mm_s2":int((drive-brake)*1000/700),"share":0,"v8_budget":110000,"kers_budget":0,"brake_force":brake,"wheel_state":synthetic_wheels()}
		endpoint.append({"id":i,"distance_mm":100000+i*100000,"distance_remainder":0,"speed_mm_s":v,"lateral_mm":0,"lateral_velocity_mm_s":0,"lateral_goal_mm":0,"plan":plan})
	solved=L.solve(endpoint,L.initial(),5000000,1)
	ck(solved.status=="PASS","hard endpoint wheel settlement "+str(solved.status))
	if solved.status=="PASS":
		var stop:Dictionary=solved.settled[0];var cap:Dictionary=solved.settled[1]
		var se:Dictionary=V.contact_energy(stop.plan,stop.result);var ce:Dictionary=V.contact_energy(cap.plan,cap.result)
		ck(absf(float(stop.result.travel_mm)-50.0)<0.000001 and float(stop.result.speed_mm_s)==0.0,"physical stop not clamped free distance")
		ck(not se.is_empty() and se.brake_j==350 and se.governor_j==0 and absi(int(se.residual_j))<=5,"stop wheel energy closure")
		ck(absf(float(cap.result.travel_mm)-21195.0)<0.000001 and float(cap.result.speed_mm_s)==106000.0,"physical cap piecewise displacement")
		ck(not ce.is_empty() and ce.governor_j==7420 and absi(int(ce.residual_j))<=5,"governor separate from engine and brake work")
		ck(solved.state.last.boundary_hits.size()==2,"both hard endpoint events recorded")
		var h:Dictionary=solved.state.last
		var before_stop:Dictionary=L.sample_motion(h,0,0.05)
		var after_stop:Dictionary=L.sample_motion(h,0,0.15)
		ck(L.motion_valid(h) and absf(float(before_stop.distance_mm)-100037.5)<0.000001 and absf(float(before_stop.vx_mm_s)-500.0)<0.000001,"visual sample follows braking parabola")
		ck(absf(float(after_stop.distance_mm)-100050.0)<0.000001 and float(after_stop.vx_mm_s)==0.0,"visual sample stays stopped")
		ck(L.sample_motion(h,0,-0.001).is_empty() and L.sample_motion(h,0,0.201).is_empty(),"visual trace never extrapolates")
		var bad_trace:Dictionary=h.duplicate(true);bad_trace.intervals[0].motion[0].ax_mm_s2+=100.0
		ck(not L.motion_valid(bad_trace),"altered visual acceleration rejected")
	# Controlled actual adapter path: limited lateral free force with
	# unchanged 4000 N rear drive, already reserved corner force.
	var maneuver:Array=[]
	for i in range(2):
		var drive:int=4000 if i==0 else 0
		var plan:Dictionary={"settle_energy":true,"advanced":true,"step_ms":200,"old_velocity":40000,"next_speed":40000,"unclamped_speed":40000,"braking":false,"mass_kg":700,"drag_n":0,"rolling_n":0,"engine_n":drive,"proposal_n":drive,"force_n":drive,"acceleration_mm_s2":int(drive*1000/700),"share":0,"v8_budget":100000,"kers_budget":0,"brake_force":0,"wheel_state":grip_plan().wheel_state}
		maneuver.append({"id":i,"distance_mm":100000+i*100000,"distance_remainder":0,"speed_mm_s":40000,"lateral_mm":0,"lateral_velocity_mm_s":0,"lateral_goal_mm":2200 if i==0 else 0,"plan":plan})
	var unchanged:PackedByteArray=var_to_bytes(maneuver)
	solved=L.solve(maneuver,L.initial(),5000000,1)
	ck(solved.status=="PASS","actual adapter maneuver budget "+str(solved.status))
	if solved.status=="PASS":
		var h:Dictionary=solved.state.last;var a:Dictionary=h.actors[0];var g:Dictionary=a.maneuver_budget
		ck(g.limited and int(g.force_n)==2000 and int(h.grip_limited_actors)==1,"actual spare force limited before solver")
		ck(absf(float(a.y_mm)-2000.0/700.0*20.0)<0.000001 and absf(float(a.vy_mm_s)-2000.0/700.0*200.0)<0.000001,"actual bounded trajectory matches independent arithmetic")
		ck(absf(float(a.external_y_work_j)-2000.0*float(a.y_mm)/1000.0)<0.00001 and absf(float(h.maneuver_work_upper_j)-560.0)<0.00001,"actual separate mechanical work certificate")
		ck(int(a.drive_n)==4000 and int(g.rear_long_n)==4000 and V.contact_energy(solved.settled[0].plan,solved.settled[0].result).applied_n==4000,"maneuver does not change funded drive")
	ck(var_to_bytes(maneuver)==unchanged,"maneuver adapter input immutable")
	maneuver[0].plan.erase("wheel_state")
	ck(L.solve(maneuver,L.initial(),5000000,1).status=="INVALID_PLANAR_TYRE_BUDGET","missing prepared axle state rejects instead of bypass")
	# Controlled adapter reverses lateral direction without spending
	# any V8/KERS energy. The previous checkpoint has signed work only.
	var reversal:Array=[]
	for i in range(2):
		var plan:Dictionary={"settle_energy":true,"advanced":true,"step_ms":200,"old_velocity":40000,"next_speed":40000,"unclamped_speed":40000,"braking":false,"mass_kg":700,"drag_n":0,"rolling_n":0,"engine_n":0,"proposal_n":0,"force_n":0,"acceleration_mm_s2":0,"share":0,"v8_budget":0,"kers_budget":0,"brake_force":0,"wheel_state":synthetic_wheels()}
		reversal.append({"id":i,"distance_mm":100000+i*100000,"distance_remainder":0,"speed_mm_s":40000,"lateral_mm":0,"lateral_velocity_mm_s":-1000 if i==0 else 0,"lateral_goal_mm":2200 if i==0 else 0,"plan":plan})
	var legacy:Dictionary=L.initial()
	legacy.actuator_work_j=123.0
	solved=L.solve(reversal,legacy,5000000,9)
	ck(solved.status=="PASS","actual adapter gross reversal "+str(solved.status))
	if solved.status=="PASS":
		var h:Dictionary=solved.state.last;var a:Dictionary=h.actors[0];var exchange:Dictionary=solved.state.maneuver_exchange
		ck(absf(float(a.lateral_input_j)-686.0)<0.00001 and absf(float(a.lateral_removed_j)-350.0)<0.00001,"independent gross reversal energy")
		ck(absf(float(a.lateral_path_mm)-123.33333333333333)<0.000001 and absf(float(a.y_mm)-40.0)<0.000001,"reversal path exceeds net displacement")
		ck(exchange.first_tick==9 and exchange.baseline_net_j==123.0 and absf(float(solved.state.actuator_work_j)-459.0)<0.00001,"legacy net baseline without fabricated gross history")
		ck(float(a.v8_exact_j)==0.0 and float(a.kers_exact_j)==0.0,"lateral exchange not charged to longitudinal sources")
		var altered:Dictionary=a.duplicate(true);altered.lateral_path_mm=absf(float(a.y_mm))
		ck(not T.maneuver_exchange(a.maneuver_budget,float(a.y_mm),altered),"net-only path substitution rejected")
	print("HYPER30651_LIVE_PLANAR "+JSON.stringify({"checks":checks,"failures":failures,"persistence_cases":int(persistence.cases),"persistence_pass":int(persistence.passed),"persistence_ticks":int(persistence.ticks),"persistence_impulses":int(persistence.impulses),"persistence_reaction_ticks":int(persistence.reaction_ticks),"scope":"real_kernel_opt_in_planar_controlled_track","status":"PASS" if failures.is_empty() else "FAIL"}))
	quit(0 if failures.is_empty() else 1)
