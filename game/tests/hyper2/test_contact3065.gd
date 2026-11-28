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
func run()->void:
	var hit:Dictionary=C.sweep([0,0],[20000,0],[10000,0],[10000,0],LAP)
	ck(hit.get("kind")=="LONGITUDINAL" and hit.get("enter_ppm")==250000 and hit.get("exit_ppm")==750000,"swept rear approach between endpoints")
	ck(C.sweep([0,0],[20000,0],[10000,2200],[10000,2200],LAP).is_empty(),"parallel corridors never touch")
	hit=C.sweep([0,0],[10000,280],[0,2000],[10000,1720],LAP)
	ck(hit.get("kind")=="LATERAL" and hit.get("end_overlap")==true,"lateral convergence")
	ck(C.sweep([0,0],[2000,0],[6000,1600],[6000,2600],LAP).is_empty(),"axis overlap at different times is not contact")
	hit=C.sweep([LAP-7000,0],[LAP-1000,0],[1000,0],[1000,0],LAP)
	ck(hit.get("kind")=="LONGITUDINAL","finish line wrap")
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
	var s:Dictionary=S.create("GBR","Chuva intensa",2026);s.hyper3065_physics=true
	var k=K.new();ck(k.initialize(s) and int(k.state.hyper_evolution_revision)==16,"opt-in revision")
	var legacy_s:Dictionary=s.duplicate(true);legacy_s.erase("hyper3065_physics");legacy_s.hyper3064_physics=true
	var legacy=K.new();ck(legacy.initialize(legacy_s),"stable revision")
	ck(not legacy.state.has(C.KEY),"legacy state unchanged")
	k.step_ticks(900);legacy.step_ticks(900)
	ck(k.contact_projected_hash()==legacy.sporting_hash(),"complete projected sporting state parity")
	var copy=K.new();ck(copy.restore(k.checkpoint()),"checkpoint")
	k.step_ticks(50);copy.step_ticks(50);legacy.step_ticks(50)
	ck(k.sporting_hash()==copy.sporting_hash(),"deterministic continuation")
	ck(k.contact_projected_hash()==legacy.sporting_hash(),"continued sporting parity")
	var ui=UI.instantiate();root.add_child(ui);await process_frame
	ui.wet_racecraft_choice.button_pressed=true;ui.contact_choice.button_pressed=true
	ck(not ui.wet_racecraft_choice.button_pressed,"exclusive mode")
	ui._start();ui.running=false;ui.k.step_ticks(100);ui._redraw()
	ck(int(ui.k.state.hyper_evolution_revision)==16 and ui.checkpoint_path==ui.SAVE3065,"independent UI mode")
	ui.queue_free();await process_frame
	print("HYPER3065_CONTACT ",JSON.stringify({"checks":checks,"failures":failures,"status":"PASS" if failures.is_empty() else "FAIL"}))
	quit(0 if failures.is_empty() else 1)
