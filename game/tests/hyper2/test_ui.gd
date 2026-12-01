extends SceneTree
const Console=preload("res://experimental/hyper2/console.tscn")
const View=preload("res://experimental/hyper2/view_3d.gd")
const Planar=preload("res://experimental/hyper2/contact_planar_live_30651.gd")
func _initialize()->void:call_deferred("run")
func run()->void:
	var ui=Console.instantiate(); root.add_child(ui); await process_frame
	ui.checkpoint_path="user://hyper2_qa_checkpoint.bin"
	ui._start(); ui.running=false; ui.k.step_ticks(350); ui._redraw()
	var ok:bool=ui.k.initialized and ui.ranking.text.contains("Sebastian Vettel") and ui.map_view.rows.size()==24
	ui.accumulator=3.73; ui._speed(1.0); ok=ok and absf(ui.accumulator-0.13)<0.0001
	ui._save(); var hash_value:String=ui.k.sporting_hash(); ui.k.step_ticks(3); ui._load(); ok=ok and ui.k.sporting_hash()==hash_value
	ui.quality.observe(ui.k.state); ui.quality.observe(ui.k.state); ok=ok and ui.quality.report().observed_ticks==1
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
	if DisplayServer.get_name()!="headless":
		await process_frame; await process_frame
		root.get_texture().get_image().save_png("res://qa/hyper2/console.png")
		ui._open_3d(); await process_frame; await process_frame; await process_frame
		ui.view_3d.feed(ui.k.state.cars,ui.selected_id)
		for i in range(10): await process_frame
		ok=ok and ui.view_3d.track_3d.live_cars.size()==24 and ui.k.sporting_hash()==hash_value
		var image:Image=ui.view_3d.viewport_3d.get_texture().get_image()
		if image!=null and not image.is_empty():image.save_png("res://qa/hyper2/tv3d.png")
		else:ok=false
	print("HYPER2_UI ","PASS" if ok else "FAIL")
	quit(0 if ok else 1)
