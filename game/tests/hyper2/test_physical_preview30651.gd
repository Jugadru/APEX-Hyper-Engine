extends SceneTree
const Console=preload("res://experimental/hyper2/console.tscn")
const View=preload("res://experimental/hyper2/view_3d.gd")
const Planar=preload("res://experimental/hyper2/contact_planar_live_30651.gd")
func _initialize()->void:call_deferred("run")
# Compare the same simulated instant at three real playback rates.
# Checkpoints are binary-round-tripped independently of the viewport.
func clock_checks(ui)->Dictionary:
	var failures:Array[String]=[]
	var cases:int=0;var passes:int=0
	var baseline:Dictionary={}
	for rate in [1.0,2.0,5.0]:
		cases+=1
		ui.preview_kernel=ui.make_physical_preview("Seco")
		if ui.preview_kernel==null or not ui.preview_kernel.step_tick():
			failures.append("initial preview "+str(rate));continue
		ui.preview_time=0.0;ui.preview_done=false;ui.preview_running=true;ui.preview_rate=rate
		# 1.25 simulated seconds, regardless of wall-clock rate.
		for i in range(25):ui.advance_physical_preview(0.05/rate)
		var tick:int=int(ui.preview_kernel.state.tick)
		var sample:float=float(ui.preview_time)
		var hash_value:String=ui.preview_kernel.sporting_hash()
		var trace:Dictionary=ui.preview_kernel.state[Planar.KEY].last
		var id:int=int(ui.preview_kernel.state.cars[0].id)
		var pose:Dictionary=Planar.sample_motion(trace,id,sample)
		var ok:bool=tick==7 and absf(sample-0.05)<0.000000001 and not pose.is_empty()
		if baseline.is_empty():baseline={"hash":hash_value,"trace":var_to_bytes(trace),"pose":pose}
		else:ok=ok and baseline.hash==hash_value and baseline.trace==var_to_bytes(trace) and absf(float(baseline.pose.distance_mm)-float(pose.distance_mm))<0.000001 and absf(float(baseline.pose.y_mm)-float(pose.y_mm))<0.000001
		ui.preview_running=false;ui.advance_physical_preview(1.0)
		ok=ok and ui.preview_time==sample and ui.preview_kernel.sporting_hash()==hash_value
		var saved:Dictionary=bytes_to_var(var_to_bytes(ui.physical_preview_checkpoint()))
		var invalid:Dictionary=saved.duplicate(true);invalid.time_s=0.21
		ok=ok and not ui.restore_physical_preview(invalid) and ui.preview_kernel.sporting_hash()==hash_value and ui.preview_time==sample
		invalid=saved.duplicate(true);invalid.rate=3.0
		ok=ok and not ui.restore_physical_preview(invalid)
		invalid=saved.duplicate(true);invalid.done=true
		ok=ok and not ui.restore_physical_preview(invalid)
		invalid=saved.duplicate(true);invalid.kernel=ui.k.checkpoint()
		ok=ok and not ui.restore_physical_preview(invalid)
		ui.preview_running=true;ui.advance_physical_preview(0.1/rate)
		var continued_hash:String=ui.preview_kernel.sporting_hash();var continued_time:float=ui.preview_time
		ok=ok and ui.restore_physical_preview(saved) and not ui.preview_running and ui.preview_kernel.sporting_hash()==hash_value and ui.preview_time==sample
		ui.preview_running=true;ui.advance_physical_preview(0.1/rate)
		ok=ok and ui.preview_kernel.sporting_hash()==continued_hash and absf(ui.preview_time-continued_time)<0.000000001
		# Finish by consuming every interval, never extrapolate past 6 s.
		for i in range(120):
			if ui.preview_done:break
			ui.advance_physical_preview(0.1/rate)
		ok=ok and ui.preview_done and not ui.preview_running and int(ui.preview_kernel.state.tick)==30 and ui.preview_time==0.2
		ok=ok and not ui.decode_physical_preview(ui.physical_preview_checkpoint()).is_empty()
		if ok:passes+=1
		else:failures.append("clock/checkpoint parity "+str(rate))
	# Actual file round-trip uses the preview path only.
	ui.preview_kernel=ui.make_physical_preview("Chuva intensa")
	var disk_ok:bool=ui.preview_kernel!=null
	if disk_ok:
		disk_ok=ui.preview_kernel.step_tick()
		if disk_ok:
			ui.preview_time=0.075;ui.preview_rate=2.0;ui.preview_done=false;ui.preview_running=false
			var wanted:String=ui.preview_kernel.sporting_hash()
			ui._save_physical_preview()
			disk_ok=not ui.read_physical_preview_file(ui.PREVIEW_SAVE).is_empty()
			ui.preview_time=0.12
			ui._load_physical_preview()
			disk_ok=disk_ok and ui.preview_kernel.sporting_hash()==wanted and ui.preview_time==0.075 and ui.preview_rate==2.0 and not ui.preview_running
			# Do not leave test artifacts in isolated user data.
			for suffix in ["",".bak",".tmp"]:
				var path:String=ui.PREVIEW_SAVE+suffix
				if FileAccess.file_exists(path):DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if not disk_ok:failures.append("exclusive preview file round trip")
	ui.preview_kernel=null;ui.preview_running=false
	return {"cases":cases,"passed":passes,"disk":disk_ok,"failures":failures}

func run()->void:
	var ui=Console.instantiate(); root.add_child(ui); await process_frame
	ui._start(); ui.running=false
	var ok:bool=ui.k.initialized
	var hash_value:String=ui.k.sporting_hash()
	var original_queue:PackedByteArray=var_to_bytes(ui.k.queue.export_state())
	var original_path:String=ui.checkpoint_path
	# Read-only physical projection is also checked in headless CI.
	var preview=ui.make_physical_preview("Seco")
	ok=ok and preview!=null
	if preview!=null:
		ok=ok and preview.step_tick()
		var trace:Dictionary=preview.state[Planar.KEY].last
		var preview_hash:String=preview.sporting_hash()
		var projection=View.new()
		projection.total=float(preview.state.lap_length_mm)
		for sample in preview.state.track_profile:
			projection.points.append(Vector2(float(sample.x)/1000.0,float(sample.y)/1000.0))
			projection.lengths.append(float(sample.start_mm))
		for t in [0.0,0.05,0.1,0.15,0.2]:
			var field:Array=projection.physical_rows(preview.state.cars,trace,t)
			ok=ok and field.size()==24
			for row in field:
				var sample:Dictionary=Planar.sample_motion(trace,int(row.id),t)
				var center:Vector2=projection.point(float(sample.distance_mm)/projection.total)
				var direction:Vector2=row.route_direction
				var expected:Vector2=center+Vector2(-direction.y,direction.x)*float(sample.y_mm)/1000.0
				ok=ok and row.physical_motion and Vector2(row.route_point).distance_to(expected)<0.0002 and absf(float(row.physical_speed_mm_s)-float(sample.vx_mm_s))<0.000001
		ok=ok and projection.physical_rows(preview.state.cars,trace,-0.1).is_empty() and projection.physical_rows(preview.state.cars,trace,0.21).is_empty()
		projection.free()
		ok=ok and preview.sporting_hash()==preview_hash and ui.k.sporting_hash()==hash_value
		if DisplayServer.get_name()!="headless":
			ui._open_physical_preview();ui.preview_running=false
			await process_frame;await process_frame
			var view=ui.preview_view
			var h:Dictionary=ui.preview_kernel.state[Planar.KEY].last
			var physical_hash:String=ui.preview_kernel.sporting_hash()
			for t in [0.0,0.05,0.1,0.15,0.2]:
				ok=ok and view.show_physical(ui.preview_kernel.state.cars,h,t,int(ui.preview_kernel.state.cars[0].id),0.01)
				var rows:Array=view.physical_rows(ui.preview_kernel.state.cars,h,t)
				for row in rows:
					var node:Node3D=view.track_3d.live_cars[int(row.id)]
					var target:Vector3=view.track_3d.track_point_to_world(row.route_point)+Vector3(0,0.055,0)
					ok=ok and node.position.distance_to(target)<0.0002 and not view.track_3d.occupation.has(int(row.id)) and node.visible
			ok=ok and ui.preview_kernel.sporting_hash()==physical_hash and ui.k.sporting_hash()==hash_value
			ui._close_physical_preview()
	var clock:Dictionary=clock_checks(ui)
	for failure in clock.failures:printerr("FAIL ",failure)
	ok=ok and int(clock.passed)==int(clock.cases) and int(clock.cases)==3 and bool(clock.disk)
	ok=ok and ui.k.sporting_hash()==hash_value and var_to_bytes(ui.k.queue.export_state())==original_queue and ui.checkpoint_path==original_path
	print("HYPER30651_PHYSICAL_PREVIEW "+JSON.stringify({"status":"PASS" if ok else "FAIL","graphical":DisplayServer.get_name()!="headless","scope":"controlled_preview_projection_and_state_isolation","clock_cases":clock.cases,"clock_pass":clock.passed,"checkpoint_file":clock.disk,"failures":clock.failures}))
	quit(0 if ok else 1)
