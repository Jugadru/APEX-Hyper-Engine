extends SceneTree
# IMPACT-01: observe actual committed preview ticks; never write sporting state.
const Console=preload("res://experimental/hyper2/console.tscn")
const Planar=preload("res://experimental/hyper2/contact_planar_live_30651.gd")
func _initialize()->void:
	call_deferred("run")
func fail(message:String)->void:
	printerr("APEX_IMPACT_EXPORT_FAIL "+message)
	quit(1)
func collect(ui)->Dictionary:
	var climates:Array=[]
	for climate in ["Seco","Chuva intensa"]:
		var k=ui.make_physical_preview(climate)
		if k==null:return {}
		var ticks:Array=[]
		for i in range(30):
			if not k.step_tick():return {}
			var h:Dictionary=k.state[Planar.KEY].last
			var before:String=k.sporting_hash()
			var trace_bytes:PackedByteArray=var_to_bytes(h)
			if h.actors.size()!=24 or not Planar.motion_valid(h):return {}
			# JSON round trip is the transport, not a second physics state.
			var copied:Dictionary=h.duplicate(true)
			if k.sporting_hash()!=before or var_to_bytes(k.state[Planar.KEY].last)!=trace_bytes:return {}
			ticks.append({"index":i,"sporting_hash":before,"trace":copied})
		climates.append({"weather":"dry" if climate=="Seco" else "wet","ticks":ticks})
	return {"schema":1,"scope":"controlled opt-in planar preview; read only","climates":climates}
func run()->void:
	var dest:String=OS.get_environment("APEX_IMPACT_EXPORT")
	if dest.is_empty():
		fail("destination");return
	var ui=Console.instantiate()
	root.add_child(ui)
	await process_frame
	ui._start()
	ui.running=false
	if not ui.k.initialized:
		fail("console");return
	var first:Dictionary=collect(ui)
	var second:Dictionary=collect(ui)
	if first.is_empty() or second.is_empty():
		fail("trace");return
	var a:String=JSON.stringify(first,"",true,true)
	var b:String=JSON.stringify(second,"",true,true)
	if a!=b:
		fail("repeat");return
	var file:=FileAccess.open(dest,FileAccess.WRITE)
	if file==null:
		fail("file");return
	file.store_string(a+"\n")
	file.close()
	print("APEX_IMPACT_EXPORT "+JSON.stringify({"status":"PASS","climates":2,"ticks":60,"actors_per_tick":24,"read_only":true,"repeat":true}))
	ui.queue_free()
	await process_frame
	quit(0)
