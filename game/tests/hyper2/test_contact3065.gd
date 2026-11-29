extends SceneTree
const C=preload("res://experimental/hyper2/contact_3065.gd")
const K=preload("res://experimental/hyper2/kernel.gd")
const S=preload("res://experimental/hyper/scenario.gd")
const UI=preload("res://experimental/hyper2/console.tscn")
const LAP:=1000000
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
# Synthetic braking oracle inspired by the accident mechanism, not historical telemetry.
# Uses the production rear_cap/sweep and bounded trapezoidal motion.
func braking_fixture(delay:int,brake:int,lateral:int=0)->Dictionary:
	var rear:int=0;var front:int=40000;var vr:int=70000;var vf:int=55000
	var min_gap:int=front;var impact:Dictionary={}
	for i in range(50):
		var next_front:int=maxi(18000,vf-2400)
		var cap:int=106000 if i<delay else C.rear_cap(front-rear,maxi(0,vf-(2400 if i>0 else 0)),brake,400)
		var next_rear:int=mini(vr,maxi(cap,vr-brake/5))
		var ar:int=rear+(vr+next_rear)/10;var bf:int=front+(vf+next_front)/10
		impact=C.sweep([rear,lateral],[ar,lateral],[front,0],[bf,0],LAP)
		min_gap=mini(min_gap,bf-ar)
		if not impact.is_empty():return {"hit":true,"min_gap":min_gap,"tick":i+1,"evidence":impact.evidence}
		rear=ar;front=bf;vr=next_rear;vf=next_front
	return {"hit":false,"min_gap":min_gap,"tick":50}
func run()->void:
	var hit:Dictionary=C.sweep([0,0],[20000,0],[10000,0],[10000,0],LAP)
	ck(hit.get("kind")=="LONGITUDINAL" and hit.get("enter_ppm")==250000 and hit.get("exit_ppm")==750000,"swept rear approach between endpoints")
	ck(C.sweep([0,0],[20000,0],[10000,2200],[10000,2200],LAP).is_empty(),"parallel corridors never touch")
	hit=C.sweep([0,0],[10000,280],[0,2000],[10000,1720],LAP)
	ck(hit.get("kind")=="LATERAL" and hit.get("end_overlap")==true,"lateral convergence")
	ck(C.sweep([0,0],[2000,0],[6000,1600],[6000,2600],LAP).is_empty(),"axis overlap at different times is not contact")
	hit=C.sweep([LAP-7000,0],[LAP-1000,0],[1000,0],[1000,0],LAP)
	ck(hit.get("kind")=="LONGITUDINAL","finish line wrap")
	ck(C.sweep([0,0],[20000,0],[10000,0],[10000,0],LAP).evidence=="CENTER_CROSSING","center crossing distinct from impact")
	var late:Dictionary=braking_fixture(3,16000)
	var timely:Dictionary=braking_fixture(0,16000)
	var low_grip:Dictionary=braking_fixture(0,6500)
	var separate_lane:Dictionary=braking_fixture(3,16000,2200)
	ck(late.hit and not timely.hit and timely.min_gap>C.LENGTH_MM,"BARCELONA_2012_REAR_END late vs timely reaction")
	ck(low_grip.hit,"same reaction with insufficient braking can collide")
	ck(not separate_lane.hit,"separate lateral corridor")
	ck(C.rear_cap(40000,55000,6500,400)<C.rear_cap(40000,55000,16000,400),"lower available braking requires earlier caution")
	ck(C.rear_cap(40000,55000,16000,600)<C.rear_cap(40000,55000,16000,200),"larger reaction horizon reduces target")
	print("BARCELONA_2012_REAR_END ",JSON.stringify({"synthetic":true,"late":late,"timely":timely,"low_grip":low_grip,"separate_lane":separate_lane}))
	var crossing:Dictionary=C.initial()
	C.observe(crossing,{1:[10000,0],2:[16000,0]},{1:[12000,0],2:[16000,0]},LAP,1)
	C.observe(crossing,{1:[12000,0],2:[16000,0]},{1:[18000,0],2:[16000,0]},LAP,2)
	ck(crossing.total==1 and crossing.crossing_samples==1 and crossing.evidence.BOUNDARY_ENTRY==1,"penetration counted inside existing episode")
	var a:Dictionary={1:[10000,0],2:[14000,0]}
	var b:Dictionary={2:[15000,0],1:[11000,0]}
	var ledger:Dictionary=C.initial()
	C.observe(ledger,a,b,LAP,1)
	ck(ledger.total==1 and ledger.active.size()==1,"first episode")
	C.observe(ledger,b,b,LAP,2)
	ck(ledger.total==1,"persistent overlap counted once")
	var separated:Dictionary={1:[11000,0],2:[20000,0]}
	C.observe(ledger,b,separated,LAP,3)
	ck(ledger.total==1 and ledger.active.is_empty(),"episode closes on separation")
	var returning:Dictionary={1:[17000,0],2:[20000,0]}
	C.observe(ledger,separated,returning,LAP,4)
	ck(ledger.total==2 and ledger.active.size()==1,"separate episode counted again")
	var reverse:Dictionary=C.initial()
	C.observe(reverse,{2:[14000,0],1:[10000,0]},b,LAP,1)
	ck(reverse.history[0]==ledger.history[0],"stable order")
	var invalid_motion:Dictionary=C.initial()
	C.observe(invalid_motion,a,{1:[90000,0],2:[15000,0]},LAP,1)
	ck(invalid_motion.total==0 and invalid_motion.skipped_motion==1,"nonphysical motion excluded")
	var roster:Array=[{"id":1},{"id":2}]
	ck(C.valid(ledger,roster,4),"valid ledger")
	var forged:Dictionary=ledger.duplicate(true);forged.history[0].exit_ppm=-1
	ck(not C.valid(forged,roster,4),"invalid contact interval rejected")
	var bounded:Dictionary=C.initial()
	for i in range(300):
		C.observe(bounded,a,b,LAP,i*2+1)
		C.observe(bounded,b,{},LAP,i*2+2)
	ck(bounded.total==300 and bounded.history.size()==256 and bounded.evicted==44 and C.valid(bounded,roster,600),"bounded history and accounting")
	var s:Dictionary=S.create("GBR","Chuva intensa",2026);s.hyper3065_physics=true;s.hyper3065_shadow=true
	var k=K.new();ck(k.initialize(s) and int(k.state.hyper_evolution_revision)==16,"opt-in revision")
	var legacy_s:Dictionary=s.duplicate(true);legacy_s.erase("hyper3065_physics");legacy_s.erase("hyper3065_shadow");legacy_s.hyper3064_physics=true
	var legacy=K.new();ck(legacy.initialize(legacy_s),"stable revision")
	ck(not legacy.state.has(C.KEY),"legacy state unchanged")
	k.step_ticks(900);legacy.step_ticks(900)
	ck(k.contact_projected_hash()==legacy.sporting_hash(),"complete projected sporting state parity")
	var copy=K.new();ck(copy.restore(k.checkpoint()),"checkpoint")
	k.step_ticks(50);copy.step_ticks(50);legacy.step_ticks(50)
	ck(k.sporting_hash()==copy.sporting_hash(),"deterministic continuation")
	ck(k.contact_projected_hash()==legacy.sporting_hash(),"continued sporting parity")
	var live_s:Dictionary=s.duplicate(true);live_s.erase("hyper3065_shadow")
	var live=K.new();ck(live.initialize(live_s) and live.state.contact_3065.prevention,"live mode enables prevention")
	var rear_car:Dictionary=live.state.cars[0].duplicate(true);var front_car:Dictionary=live.state.cars[1].duplicate(true)
	for row in [rear_car,front_car]:
		row.finished=false;row.pit_stage="TRACK";row.progress_units=10000;row.racecraft.lane="CENTER";row.mega_30.lateral_mm=0;row.traffic_speed_cap_mm_s=106000
	rear_car.dynamics.distance_mm=100000;rear_car.dynamics.speed_mm_s=70000
	front_car.dynamics.distance_mm=140000;front_car.dynamics.speed_mm_s=55000
	var control:Dictionary=C.initial();C.apply_caps([front_car,rear_car],LAP,control)
	ck(rear_car.traffic_speed_cap_mm_s<70000 and front_car.traffic_speed_cap_mm_s==106000 and control.brake_demands==1,"live traffic cap only restricts approaching car")
	rear_car.traffic_speed_cap_mm_s=106000;rear_car.mega_30.lateral_mm=-2200;rear_car.racecraft.lane="LEFT"
	C.apply_caps([rear_car,front_car],LAP,control)
	ck(rear_car.traffic_speed_cap_mm_s==106000,"clear side corridor not artificially slowed")
	# REV4: actual lateral motion and queue anticipation; no mutation of
	# target lane or distance. Tests use cloned actors, not fabricated GP data.
	var safety:Dictionary={"lateral_hold_samples":0,"queue_cap_samples":0}
	var fast:Dictionary=rear_car.duplicate(true);var slow:Dictionary=front_car.duplicate(true)
	fast.dynamics.distance_mm=100000;fast.dynamics.speed_mm_s=47000
	slow.dynamics.distance_mm=118000;slow.dynamics.speed_mm_s=6000
	fast.mega_30.lateral_mm=-2200;fast.racecraft.lane="CENTER"
	slow.mega_30.lateral_mm=0;slow.racecraft.lane="CENTER"
	var steps:Dictionary=C.plan_lateral([fast,slow],LAP,safety)
	ck(int(steps[int(fast.id)])==0 and int(safety.lateral_hold_samples)==1,"hold lateral return beside closing slow traffic")
	ck(fast.mega_30.lateral_mm==-2200 and fast.racecraft.lane=="CENTER","guard never teleports or rewrites intent")
	ck(not C.physical_corridors_conflict(fast,slow,steps),"held separated corridor not treated as occupied")
	var flipped:Dictionary=C.plan_lateral([slow,fast],LAP,{"lateral_hold_samples":0})
	ck(steps==flipped,"lateral guard independent of roster order")
	fast.dynamics.distance_mm=LAP-18000;slow.dynamics.distance_mm=1000
	steps=C.plan_lateral([fast,slow],LAP,safety)
	ck(int(steps[int(fast.id)])==0,"guard across start finish and lapped traffic")
	fast.dynamics.distance_mm=100000;slow.dynamics.distance_mm=400000
	steps=C.plan_lateral([fast,slow],LAP,safety)
	ck(int(steps[int(fast.id)])==280,"return proceeds when longitudinal corridor is clear")
	fast.dynamics.distance_mm=100000;slow.dynamics.distance_mm=118000
	fast.mega_30.lateral_mm=0;fast.racecraft.lane="LEFT"
	steps=C.plan_lateral([fast,slow],LAP,safety)
	ck(int(steps[int(fast.id)])==-280,"diverging escape not blocked")
	var queue:Dictionary=C.initial()
	fast.mega_30.lateral_mm=0;fast.racecraft.lane="CENTER";fast.dynamics.distance_mm=100000;fast.dynamics.speed_mm_s=70000;fast.traffic_speed_cap_mm_s=106000
	slow.dynamics.distance_mm=340000;slow.dynamics.speed_mm_s=10000;slow.traffic_speed_cap_mm_s=10000
	steps=C.plan_lateral([fast,slow],LAP,safety)
	C.apply_caps([fast,slow],LAP,queue,{},safety,steps)
	ck(int(fast.traffic_speed_cap_mm_s)<70000 and int(slow.traffic_speed_cap_mm_s)==10000 and int(safety.queue_cap_samples)>0,"anticipate slow queue outside legacy 180m preview")
	ck(C.queue_cap(10000,0,6000,400)==0,"stationary queue clearance retained")
	ck(C.queue_preview(80000,5000,400,4655000)>800000,"high speed weak braking extends preview")
	ck(C.queue_preview(80000,5000,400,4655000)>C.queue_preview(80000,12000,400,4655000),"preview grows with reduced braking")
	# Bounded kinematic scenario starts at the new physically determined
	# preview distance; checks the production cap, not a position clamp.
	var vr:int=80000;var vf:int=10000;var pos_r:int=0
	var pos_f:int=C.queue_preview(vr,5000,400,4655000)
	var min_gap:int=pos_f
	for tick in range(180):
		var nr:int=mini(vr,maxi(C.queue_cap(pos_f-pos_r,vf,5000,400),vr-1000))
		var nf:int=maxi(0,vf-3600)
		pos_r+=(vr+nr)/10;pos_f+=(vf+nf)/10
		vr=nr;vf=nf;min_gap=mini(min_gap,pos_f-pos_r)
	ck(min_gap>=C.LENGTH_MM and vr==0,"fast car stops behind braking queue without overlap")
	print("HYPER3065_QUEUE_FIXTURE "+JSON.stringify({"minimum_gap_mm":min_gap,"end_speed_mm_s":vr,"synthetic":true}))
	ck(C.queue_cap(100000,0,4000,400)<C.queue_cap(100000,0,8000,400),"weaker brakes increase caution")
	ck(C.queue_cap(100000,0,8000,600)<C.queue_cap(100000,0,8000,200),"queue reaction reserve")
	var physical:Dictionary=fast.mega_30.duplicate(true);physical.lateral_mm=-2200
	K.Mega.lane(physical,"CENTER",0,0,1,0)
	ck(physical.lateral_mm==-2200 and physical.lateral_velocity_mm_s==0,"integrator consumes held step")
	K.Mega.lane(physical,"CENTER",0,0,1)
	ck(physical.lateral_mm==-1920 and physical.lateral_velocity_mm_s==1400,"legacy step remains unchanged")
	live.step_ticks(950);var live_copy=K.new();ck(live_copy.restore(live.checkpoint()),"live prevention checkpoint")
	live.step_ticks(50);live_copy.step_ticks(50)
	ck(live.sporting_hash()==live_copy.sporting_hash(),"live prevention deterministic continuation")
	# Forensic observation must preserve the sporting hash and capture crossings
	# inside an existing episode, not merely at episode creation.
	var forensic:Dictionary={"enabled":true}
	var aa:Dictionary=rear_car.duplicate(true);var bb:Dictionary=front_car.duplicate(true)
	aa.dynamics.distance_mm=10000;bb.dynamics.distance_mm=16000
	aa.mega_30.lateral_mm=0;bb.mega_30.lateral_mm=0
	aa.racecraft.lane="CENTER";bb.racecraft.lane="CENTER"
	var field:Array=[aa,bb]
	var ledger2:Dictionary=C.initial()
	C.begin_forensics(forensic,field,0)
	C.apply_caps(field,LAP,ledger2,forensic);C.plan_forensics(forensic,field,1,0)
	var initial_rows:Dictionary=C.snapshot(field)
	aa.dynamics.distance_mm=12000
	C.observe(ledger2,initial_rows,C.snapshot(field),LAP,1,forensic)
	ck(int(forensic.get("count",0))==0,"forensics excludes mere overlap entry")
	C.begin_forensics(forensic,field,0)
	C.apply_caps(field,LAP,ledger2,forensic);C.plan_forensics(forensic,field,2,0)
	initial_rows=C.snapshot(field);aa.dynamics.distance_mm=18000
	C.observe(ledger2,initial_rows,C.snapshot(field),LAP,2,forensic)
	C.finish_forensics(forensic,field,2)
	ck(int(forensic.get("count",0))==1 and ledger2.crossing_samples==1 and ledger2.total==1,"forensics retains crossing inside episode")
	ck(forensic.get("rows",[]).size()==1 and forensic.rows[0].already_active and forensic.rows[0].has_all(["a_settled","b_settled"]),"individual evidence complete")
	var observe_a=K.new();var observe_b=K.new()
	ck(observe_a.initialize(live_s) and observe_b.initialize(live_s),"forensic parity initialization")
	observe_a.contact_forensics={"enabled":true}
	observe_a.step_ticks(300);observe_b.step_ticks(300)
	ck(observe_a.sporting_hash()==observe_b.sporting_hash(),"external forensic state does not change simulation")
	var ui=UI.instantiate();root.add_child(ui);await process_frame
	ui.wet_racecraft_choice.button_pressed=true;ui.contact_choice.button_pressed=true
	ck(not ui.wet_racecraft_choice.button_pressed,"exclusive mode")
	ui._start();ui.running=false;ui.k.step_ticks(100);ui._redraw()
	ck(int(ui.k.state.hyper_evolution_revision)==16 and ui.checkpoint_path==ui.SAVE3065 and ui.k.state.contact_3065.prevention,"independent UI mode")
	ui.queue_free();await process_frame
	print("HYPER3065_CONTACT ",JSON.stringify({"checks":checks,"failures":failures,"status":"PASS" if failures.is_empty() else "FAIL"}))
	quit(0 if failures.is_empty() else 1)
