extends SceneTree
const K=preload("res://experimental/hyper2/kernel.gd")
const S=preload("res://experimental/hyper/scenario.gd")
const P=preload("res://experimental/hyper2/pit_route_live_3065.gd")
const T=preload("res://experimental/hyper2/pit_topology_3065.gd")
const UI=preload("res://experimental/hyper2/console.tscn")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func run()->void:
	var source:Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://data/season_2012.json"))
	var lengths:Dictionary={}
	for track in source.tracks:
		var s:Dictionary=S.create(str(track.code),"Seco",2026);s.hyper3065_physics=true;s.hyper3065_pit_network=true
		var k=K.new()
		var ok:bool=k.initialize(s)
		ck(ok,"route initialization "+str(track.code))
		if not ok:continue
		var net:Dictionary=k.state[P.KEY].net
		ck(net.spurs.size()==12 and int(net.track_entry_mm)<int(net.lap_mm) and int(net.track_exit_mm)>int(net.lap_mm),"12 garage routes and wrapped exit "+str(track.code))
		lengths[str(track.code)]=net.pit.length_mm
	var esp:Dictionary=S.create("ESP","Seco",2026);esp.hyper3065_physics=true;esp.hyper3065_pit_network=true
	var live=K.new();ck(live.initialize(esp),"live Barcelona route")
	if not live.initialized or not live.state.has(P.KEY):quit(1);return
	var net:Dictionary=live.state[P.KEY].net
	var car:Dictionary=live.state.cars[0];var x:Dictionary=live.state[P.KEY]
	car.pit_requested_lap=1;car.pit_target=str(car.tire);car.pit_stage="ENTRY_OBSERVED"
	car.dynamics.distance_mm=int(net.track_entry_mm);car.dynamics.speed_mm_s=P.LIMIT
	car.progress_units=int(int(car.dynamics.distance_mm)*1000000/int(net.lap_mm))
	P.enter(car,x)
	var a:Dictionary=car[P.ACTOR]
	ck(P.position(net,a,str(car.team)).distance_to(Vector2(net.pit.points[0]))<=1.0,"entry joins separate physical road")
	var phases:Dictionary={};var last:int=int(car.dynamics.distance_mm);var monotonic:bool=true
	for i in range(1500):
		if not car.has(P.ACTOR):break
		phases[str(car[P.ACTOR].phase)]=true
		P.advance(car,x,P.freeze([car]),[car])
		monotonic=monotonic and int(car.dynamics.distance_mm)>=last
		last=int(car.dynamics.distance_mm)
	ck(not car.has(P.ACTOR) and car.pit_stage=="TRACK" and int(car.dynamics.distance_mm)==int(net.track_exit_mm),"return at downstream anchor")
	ck(monotonic and phases.has_all(["IN","DOCK","SERVICE","RELEASE","UNDOCK","OUT"]),"continuous pit and garage progression")
	ck(int(x.entries)==1 and int(x.services)==1 and int(x.exits)==1 and int(car.hyper.pit_count)==1,"single service and release accounting")
	var opponent:Dictionary=live.state.cars[1].duplicate(true)
	var subject:Dictionary=car.duplicate(true)
	var spur:Dictionary=net.spurs[str(subject.team)]
	var main_only:Array=[{"id":opponent.id,"route":"main","distance_mm":int(net.track_exit_mm),"speed_mm_s":60000}]
	var pit_busy:Array=[{"id":opponent.id,"route":"pit","s_mm":int(spur.out_mm)-10000,"speed_mm_s":15000}]
	ck(P.release_clear(net,subject,main_only,[subject]),"main lane cannot block garage")
	ck(not P.release_clear(net,subject,pit_busy,[subject]),"fast lane traffic prevents unsafe garage release")
	opponent.pit_stage="TRACK";opponent.dynamics.distance_mm=int(net.track_exit_mm)-2000
	ck(not P.merge_clear(net,subject,[subject,opponent]),"downstream merge detects actual track conflict")
	ck(int(x.hard_stop_samples)==0 and int(x.limit_samples)==0,"solo pit cycle without hard stops or overspeed")
	ck(P.entry_target(0)<P.LIMIT and P.entry_target(400000)>P.entry_target(100000),"conservative continuous entry envelope")
	var late:Dictionary=subject.duplicate(true)
	late.dynamics.distance_mm=int(net.track_entry_mm)-10000;late.dynamics.speed_mm_s=65000
	ck(not P.entry_eligible(late,net,1) and P.entry_eligible(late,net,2),"late high-speed entry rejected, next lap available")
	var fault:Dictionary=P.initial(net)
	var motion:Dictionary={"phase":"DOCK","s_mm":0,"spur_mm":0,"speed_mm_s":P.GARAGE_SPEED,"remainder":0}
	var arrived:bool=false
	for i in range(500):
		arrived=P.move(motion,"spur_mm",10308,P.GARAGE_SPEED,true,fault)
		if arrived:break
	ck(arrived and motion.speed_mm_s==0 and fault.hard_stop_samples==0,"finite docking stop without emergency clamp")
	var impossible:Dictionary={"phase":"DOCK","s_mm":0,"spur_mm":0,"speed_mm_s":P.LIMIT,"remainder":0}
	P.move(impossible,"spur_mm",100,P.LIMIT,true,fault)
	ck(fault.hard_stop_samples==1 and fault.fault_kinds.has("TERMINAL_BRAKE_DOCK"),"impossible stop is recorded not hidden")
	var follower:Dictionary={"s_mm":int(spur.out_mm)-20000}
	var reservation:Array=[{"id":opponent.id,"route":"garage","phase":"UNDOCK","team":subject.team}]
	ck(P.lane_gap(follower,int(subject.id),reservation,net)==20000,"undocking reservation visible to fast lane")
	var stopped_queue:Array=[{"id":opponent.id,"route":"pit","phase":"QUEUE","s_mm":int(spur.in_mm),"speed_mm_s":0}]
	ck(P.release_clear(net,subject,stopped_queue,[subject]),"queued teammate behind exit does not deadlock garage")
	stopped_queue[0].speed_mm_s=P.LIMIT
	ck(not P.release_clear(net,subject,stopped_queue,[subject]),"same gap at high speed is unsafe")
	stopped_queue[0].s_mm=int(spur.out_mm)-1000;stopped_queue[0].speed_mm_s=0
	ck(not P.release_clear(net,subject,stopped_queue,[subject]),"stationary obstruction at actual merge blocks release")
	var entering:Dictionary=subject.duplicate(true)
	entering.pit_stage="TRACK";entering.pit_requested_lap=1
	entering.dynamics.distance_mm=int(net.track_entry_mm)-15000
	var blocked_entry:Array=[{"id":opponent.id,"route":"pit","s_mm":1000,"speed_mm_s":0}]
	ck(P.entry_cap(entering,net,blocked_entry)<P.entry_cap(entering,net),"entry queue is anticipated before route switch")
	var far_entry:Array=[{"id":opponent.id,"route":"pit","s_mm":500000,"speed_mm_s":0}]
	ck(P.entry_cap(entering,net,far_entry)==P.entry_cap(entering,net),"distant pit traffic does not block entry")
	# Reproduce the circular wait: serviced car holds the garage, teammate
	# waits at its upstream entrance. Neither may be teleported or time-released.
	var serviced:Dictionary=subject.duplicate(true)
	var queued:Dictionary=opponent.duplicate(true);queued.team=serviced.team
	var queue_x:Dictionary=P.initial(net)
	for actor_car in [serviced,queued]:
		actor_car.pit_requested_lap=1;actor_car.pit_target=str(actor_car.tire)
		actor_car.dynamics.distance_mm=int(net.track_entry_mm);actor_car.dynamics.speed_mm_s=0
		P.enter(actor_car,queue_x)
	serviced[P.ACTOR].phase="RELEASE";serviced[P.ACTOR].s_mm=int(spur.in_mm)
	serviced[P.ACTOR].spur_mm=int(spur.dock_mm);serviced.pit_stage="PIT_OUT"
	queued[P.ACTOR].phase="QUEUE";queued[P.ACTOR].s_mm=int(spur.in_mm);queued.pit_stage="PIT_WAIT"
	var queue_roster:Array=[serviced,queued]
	var cleared:bool=false
	for i in range(300):
		var queue_field:Array=P.freeze(queue_roster)
		for actor_car in queue_roster:
			if actor_car.has(P.ACTOR):P.advance(actor_car,queue_x,queue_field,queue_roster)
		if serviced[P.ACTOR].phase=="OUT" and queued[P.ACTOR].phase=="DOCK":cleared=true;break
	ck(cleared and queue_x.hard_stop_samples==0 and queue_x.unsafe_releases==0,"double stack cycle makes progress without forced release")
	var replay=K.new();var mirror=K.new()
	ck(replay.initialize(esp) and mirror.initialize(esp),"network replay initialization")
	replay.step_ticks(400);mirror.step_ticks(400)
	ck(replay.sporting_hash()==mirror.sporting_hash(),"network deterministic")
	var copy=K.new();ck(copy.restore(replay.checkpoint()),"route network checkpoint")
	replay.step_ticks(50);copy.step_ticks(50)
	ck(replay.sporting_hash()==copy.sporting_hash(),"network restore continuation")
	var ui=UI.instantiate();root.add_child(ui);await process_frame
	ui.pit_route_choice.button_pressed=true
	ui._start();ui.running=false
	ck(ui.k.state.has(P.KEY) and ui.checkpoint_path==ui.SAVE3065_ROUTE,"UI independent route selection and save")
	ui.queue_free();await process_frame
	print("HYPER3065_PIT_LIVE "+JSON.stringify({"checks":checks,"failures":failures,"layouts":lengths,"status":"PASS" if failures.is_empty() else "FAIL"}))
	quit(0 if failures.is_empty() else 1)
