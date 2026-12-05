extends SceneTree
const Console=preload("res://experimental/hyper2/console.tscn")
const View=preload("res://experimental/hyper2/view_3d.gd")
const Planar=preload("res://experimental/hyper2/contact_planar_live_30651.gd")
const Map=preload("res://experimental/hyper/track_map.gd")
const Track=preload("res://scripts/track_3d.gd")
const CarModel=preload("res://scripts/car_model_3d.gd")
const Contact=preload("res://experimental/hyper2/contact_3065.gd")
const RigidSweep=preload("res://experimental/hyper2/contact_rigid_sweep_30651.gd")
const Compound=preload("res://experimental/hyper2/contact_compound_sweep_30651.gd")
const Rotating=preload("res://experimental/hyper2/contact_rotating_sweep_30651.gd")
const RotatingCompound=preload("res://experimental/hyper2/contact_rotating_compound_30651.gd")
const TriangleSweep=preload("res://experimental/hyper2/contact_triangle_sweep_30651.gd")
const TriangleBVH=preload("res://experimental/hyper2/contact_triangle_bvh_30651.gd")
const AngularTriangle=preload("res://experimental/hyper2/contact_triangle_angular_30651.gd")
# Stable triangle ID partition only; current bounds always refitted.
var full_mesh_topologies:Array=[]
var full_mesh_perf_index:int=0
var native_component_weather:int=0
var native_component_index:int=0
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

# Independent analytic wheel phase tests. Include reverse seek,
# large unwrapped distances and same position at different frame times.
func wheel_checks()->Dictionary:
	var cases:int=0;var passes:int=0
	var model=CarModel.new("#ffffff","Ferrari",1)
	var radius:float=0.37
	for distance in [0.0,185.0*PI,370.0*PI,740.0*PI,12345.678,9999999.75,0.0]:
		cases+=1
		Track.apply_physical_wheels(model,distance)
		var expected:float=-distance/(1000.0*radius)
		var ok:bool=model.wheel_spins.size()==4 and model.chassis.rotation==Vector3.ZERO and model.chassis.position==Vector3.ZERO
		for wheel in model.wheel_spins:
			ok=ok and absf(angle_difference(float(wheel.rotation.x),expected))<0.000002
		for pivot in model.steering_pivots:ok=ok and pivot.rotation.y==0.0
		if ok:passes+=1
	# Stationary samples: phase must not drift, even when an old
	# animation had nonzero motion speed, chassis pitch or steering.
	Track.apply_physical_wheels(model,100050.0)
	var before:Array=[]
	for wheel in model.wheel_spins:before.append(float(wheel.rotation.x))
	model.motion_speed=30.0;model.chassis.rotation.x=0.1
	for pivot in model.steering_pivots:pivot.rotation.y=0.2
	for i in range(30):Track.apply_physical_wheels(model,100050.0)
	var stopped:bool=model.chassis.rotation==Vector3.ZERO
	for i in range(model.wheel_spins.size()):stopped=stopped and float(model.wheel_spins[i].rotation.x)==float(before[i])
	for pivot in model.steering_pivots:stopped=stopped and pivot.rotation.y==0.0
	# Quarter revolution travels pi*r/2, with correct forward sign.
	var direction_ok:bool=absf(angle_difference(Track.physical_wheel_phase(0.5*PI*radius*1000.0),-PI/2.0))<0.000001
	model.free()
	return {"cases":cases,"passed":passes,"stopped":stopped,"direction":direction_ok}

# Independent load-to-pose checks, not a fitted dynamics model.
func attitude_checks()->Dictionary:
	var cases:int=0;var passed:int=0
	var model=CarModel.new("#ffffff","Ferrari",1)
	model.scale=Vector3.ONE*0.78
	# 1000 kg => 9810 N. Exact static reference: front 4512.6,
	# rear 5297.4 N. Integer load state uses 4512 / 5298 N.
	for loads in [
		{"fl":2256,"fr":2256,"rl":2649,"rr":2649,"normal_n":9810},
		{"fl":3256,"fr":3256,"rl":1649,"rr":1649,"normal_n":9810},
		{"fl":1256,"fr":1256,"rl":3649,"rr":3649,"normal_n":9810},
		{"fl":1256,"fr":3256,"rl":1649,"rr":3649,"normal_n":9810},
		{"fl":3256,"fr":1256,"rl":3649,"rr":1649,"normal_n":9810},
		{"fl":3256,"fr":3256,"rl":3649,"rr":3649,"normal_n":13810},
		{"fl":20000,"fr":20000,"rl":20000,"rr":20000,"normal_n":80000}
	]:
		cases+=1
		var old:PackedByteArray=var_to_bytes(loads)
		var pose:Dictionary=Track.physical_load_attitude(loads,1000)
		if pose.is_empty():continue
		var pitch:float=atan2((float(loads.rl+loads.rr-loads.fl-loads.fr)-784.8)/360000.0,3.1)
		var roll:float=atan2(float(loads.fl+loads.rl-loads.fr-loads.rr)/360000.0,1.5)
		var heave:float=-(float(loads.normal_n)-9810.0)/720000.0
		var expected:Vector3=Vector3(clampf(pitch,-0.035,0.035),0,clampf(roll,-0.035,0.035))
		Track.apply_physical_attitude(model,pose)
		var ok:bool=model.chassis.rotation.distance_to(expected)<0.0000001 and absf(float(model.chassis.position.y)*0.78-clampf(heave,-0.035,0.035)*0.6)<0.0000001
		ok=ok and bool(pose.limited)==(absf(pitch)>0.035 or absf(roll)>0.035 or absf(heave)>0.035)
		ok=ok and var_to_bytes(loads)==old
		if cases==2:ok=ok and float(pose.pitch_rad)<0.0
		if cases==3:ok=ok and float(pose.pitch_rad)>0.0
		if cases==4:ok=ok and float(pose.roll_rad)<0.0
		if cases==5:ok=ok and float(pose.roll_rad)>0.0
		if cases==6:ok=ok and float(pose.heave_m)<0.0
		if ok:passed+=1
	model.free()
	return {"cases":cases,"passed":passed,"invalid":Track.physical_load_attitude({"fl":-1,"fr":1,"rl":1,"rr":1,"normal_n":2},1000).is_empty() and Track.physical_load_attitude({},1000).is_empty()}

# Independent endpoint oracle using actual cylinder geometry and
# authored anchor locations, without reading implementation metadata.
# Check in model coordinates, where wheel carriers are stationary.
func linkage_certificate(model:Node3D)->Dictionary:
	var count:int=0;var max_error:float=0.0;var used:Dictionary={}
	for side in [-1.0,1.0]:
		for z in [-1.63,1.17]:
			for upper in [false,true]:
				var a:Vector3=model.chassis.transform*(Vector3(side*0.38,0.63,z+0.18) if upper else Vector3(side*0.32,0.48,z))
				var b:Vector3=Vector3(side*0.94,0.37,z) if upper else Vector3(side*0.93,0.36,z)
				var radius:float=0.026 if upper else 0.029
				var best:float=INF;var found:int=-1
				for child in model.chassis.get_children():
					if not child is MeshInstance3D or not child.mesh is CylinderMesh or used.has(child.get_instance_id()):continue
					var mesh:CylinderMesh=child.mesh
					if absf(mesh.top_radius-radius)>0.000001 or absf(mesh.bottom_radius-radius)>0.000001:continue
					var transform:Transform3D=model.chassis.transform*child.transform
					var half:Vector3=Vector3.UP*mesh.height*0.5
					var p0:Vector3=transform*(-half);var p1:Vector3=transform*half
					var error:float=maxf(p0.distance_to(a),p1.distance_to(b))
					# Cylinders may scale only axially. Preserve radius.
					error=maxf(error,maxf(absf(child.transform.basis.x.length()-1.0),absf(child.transform.basis.z.length()-1.0)))
					if error<best:best=error;found=child.get_instance_id()
				if found>=0 and best<0.000002:
					count+=1;used[found]=true;max_error=maxf(max_error,best)
	return {"links":count,"max_error":max_error}

func linkage_checks()->Dictionary:
	var model=CarModel.new("#ffffff","Ferrari",1)
	model.scale=Vector3.ONE*0.78
	var original:Dictionary={}
	for child in model.chassis.get_children():
		if child is MeshInstance3D:original[child.get_instance_id()]={"transform":child.transform,"mesh":child.mesh}
	# Gate authored geometry before changing attitude or applying a
	# transform. The source model's upper rod is diagonal in Z:
	# inboard z+0.18, outboard z. Measure actual neutral cylinders.
	var neutral:Dictionary=linkage_certificate(model)
	var captured:Array=Track.capture_physical_linkage(model)
	var neutral_ok:bool=int(neutral.links)==8 and captured.size()==8
	var upper_count:int=0;var lower_count:int=0
	for child in model.chassis.get_children():
		if not child is MeshInstance3D or not child.mesh is CylinderMesh:continue
		var mesh:CylinderMesh=child.mesh
		var half:Vector3=Vector3.UP*mesh.height*0.5
		var pa:Vector3=child.transform*(-half);var pb:Vector3=child.transform*half
		if absf(mesh.top_radius-0.026)<0.000001:
			upper_count+=1
			neutral_ok=neutral_ok and absf(float(pa.z-pb.z)-0.18)<0.000002
		elif absf(mesh.top_radius-0.029)<0.000001:
			lower_count+=1
			neutral_ok=neutral_ok and absf(float(pa.z-pb.z))<0.000002
	neutral_ok=neutral_ok and upper_count==4 and lower_count==4
	if not neutral_ok:printerr("FAIL neutral suspension geometry ",neutral," captured=",captured.size()," upper=",upper_count," lower=",lower_count)
	var pivots:Dictionary={}
	for wheel in model.wheel_spins:pivots[wheel.get_parent().get_instance_id()]=wheel.get_parent().transform
	var cases:int=0;var passed:int=0;var links:int=0;var max_error:float=0.0
	for pitch in [-0.035,0.0,0.035]:
		for roll in [-0.035,0.0,0.035]:
			for heave in [-0.035,0.0,0.035]:
				cases+=1
				var pose:Dictionary={"pitch_rad":pitch,"roll_rad":roll,"heave_m":heave}
				Track.apply_physical_attitude(model,pose)
				var ok:bool=Track.apply_physical_linkage(model)
				var certificate:Dictionary=linkage_certificate(model)
				if not ok or int(certificate.links)!=8:printerr("FAIL linkage sample ",pose," captured=",ok," certificate=",certificate)
				ok=ok and int(certificate.links)==8
				links+=int(certificate.links);max_error=maxf(max_error,float(certificate.max_error))
				for wheel in model.wheel_spins:ok=ok and wheel.get_parent().transform==pivots[wheel.get_parent().get_instance_id()]
				# Idempotence at a fixed sample; no frame accumulation.
				var before:Dictionary={}
				for child in model.chassis.get_children():
					if child is MeshInstance3D:
						before[child.get_instance_id()]=child.transform
						ok=ok and child.mesh==original[child.get_instance_id()].mesh
				ok=ok and Track.apply_physical_linkage(model)
				for child in model.chassis.get_children():
					if child is MeshInstance3D:ok=ok and child.transform==before[child.get_instance_id()]
				if ok:passed+=1
	Track.restore_physical_linkage(model)
	var restored:bool=true
	for child in model.chassis.get_children():
		if child is MeshInstance3D:restored=restored and child.transform==original[child.get_instance_id()].transform and child.mesh==original[child.get_instance_id()].mesh
	# Missing original geometry must be rejected without partial articulation.
	var removed:Node3D=null
	for child in model.chassis.get_children():
		if child is MeshInstance3D and child.mesh is CylinderMesh and absf(child.mesh.top_radius-0.029)<0.000001:
			removed=child;break
	var rejected:bool=removed!=null
	if removed!=null:
		model.chassis.remove_child(removed);removed.free()
		rejected=not Track.apply_physical_linkage(model)
		for child in model.chassis.get_children():
			if child is MeshInstance3D:rejected=rejected and child.transform==original[child.get_instance_id()].transform
	model.free()
	return {"cases":cases,"passed":passed,"links":links,"max_error":max_error,"restored":restored,"rejected":rejected,"neutral_ok":neutral_ok,"neutral_links":int(neutral.links),"upper_count":upper_count,"lower_count":lower_count}

# E-V2C1: measure the two independent coordinate systems before
# changing model dimensions. All route intervals including the seam.
func route_metric(view)->Dictionary:
	if view.points.size()<3 or view.lengths.size()!=view.points.size() or view.total<=0.0:return {}
	var minimum:float=INF;var maximum:float=0.0;var arc:float=0.0
	for i in range(view.points.size()):
		var end_mm:float=view.total if i==view.points.size()-1 else float(view.lengths[i+1])
		var physical_m:float=(end_mm-float(view.lengths[i]))/1000.0
		var world_m:float=view.points[i].distance_to(view.points[(i+1)%view.points.size()])*Track.WORLD_SCALE
		if physical_m<=0.0 or world_m<=0.0 or not is_finite(world_m):return {}
		var ratio:float=world_m/physical_m
		minimum=minf(minimum,ratio);maximum=maxf(maximum,ratio);arc+=world_m
	return {"segments":view.points.size(),"physical_lap_m":view.total/1000.0,"world_arc":arc,"long_min":minimum,"long_max":maximum,"lat_scale":Track.WORLD_SCALE,"mean":arc/(view.total/1000.0)}

# Actual geometry only, excluding focus rings, number tags and pit/UI
# markers. Traverse the original chassis and four wheel carrier trees.
func collect_meshes(node:Node3D,parent_transform:Transform3D,parts:Array)->void:
	var xf:Transform3D=parent_transform*node.transform
	if node is MeshInstance3D and node.mesh!=null:parts.append({"mesh":node.mesh,"xf":xf})
	for child in node.get_children():
		if child is Node3D:collect_meshes(child,xf,parts)

func measure_meshes(model:Node3D,exact:bool)->Dictionary:
	var parts:Array=[]
	collect_meshes(model.chassis,Transform3D.IDENTITY,parts)
	for wheel in model.wheel_spins:collect_meshes(wheel.get_parent(),Transform3D.IDENTITY,parts)
	if parts.is_empty() or model.wheel_spins.size()!=4:return {}
	var lo:=Vector3(INF,INF,INF);var hi:=Vector3(-INF,-INF,-INF)
	var vertices:int=0
	for part in parts:
		var mesh:Mesh=part.mesh;var xf:Transform3D=part.xf
		if exact:
			for i in range(mesh.get_surface_count()):
				var arrays:Array=mesh.surface_get_arrays(i)
				if arrays.size()!=Mesh.ARRAY_MAX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array or arrays[Mesh.ARRAY_VERTEX].is_empty():return {}
				var points:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
				for vertex in points:
					var v:Vector3=xf*vertex
					if not v.is_finite():return {}
					lo=lo.min(v);hi=hi.max(v);vertices+=1
		else:
			# Conservative bound: all corners of each authored mesh AABB,
			# transformed into the model root without camera or root yaw.
			var box:AABB=mesh.get_aabb()
			if not box.position.is_finite() or not box.size.is_finite() or box.size.length_squared()<=0.0:return {}
			for i in range(8):
				var v:Vector3=xf*box.get_endpoint(i)
				lo=lo.min(v);hi=hi.max(v);vertices+=1
	if vertices<=0 or not lo.is_finite() or not hi.is_finite() or not (hi-lo).is_finite():return {}
	return {"lo":lo,"hi":hi,"parts":parts.size(),"vertices":vertices}

func inside_bound(actual:Dictionary,bound:Dictionary)->bool:
	if actual.is_empty() or bound.is_empty() or int(actual.parts)!=int(bound.parts):return false
	for axis in range(3):
		if float(actual.lo[axis])<float(bound.lo[axis])-0.000002 or float(actual.hi[axis])>float(bound.hi[axis])+0.000002:return false
	return true

# Exact neutral vertex extents and sampled combined compliance envelope.
# This is a measured baseline, not a claim of collision-free geometry.
func geometry_audit(metric:Dictionary,calibrated:bool=false)->Dictionary:
	var model=CarModel.new("#ffffff","Ferrari",1)
	model.scale=Vector3.ONE*0.78
	if calibrated:Track.apply_physical_dimensions(model)
	var neutral:Dictionary=measure_meshes(model,true)
	var neutral_box:Dictionary=measure_meshes(model,false)
	var ok:bool=inside_bound(neutral,neutral_box)
	var lo:=Vector3(INF,INF,INF);var hi:=Vector3(-INF,-INF,-INF)
	var cases:int=0;var passes:int=0;var vertices:int=0
	var conservative_ratio:float=0.0;var fit:int=0
	var half_width:float=Contact.WIDTH_MM/2000.0*float(metric.lat_scale)
	var half_length:float=Contact.LENGTH_MM/2000.0*float(metric.long_min)
	for pitch in [-0.035,0.0,0.035]:
		for roll in [-0.035,0.0,0.035]:
			for heave in [-0.035,0.0,0.035]:
				for drs in [0.0,-0.48]:
					cases+=1
					# Sample both DRS endpoints and four wheel phases across
					# the matrix. Not a continuous rotational envelope.
					Track.apply_physical_wheels(model,float(cases%4)*370.0*PI/2.0)
					Track.apply_physical_attitude(model,{"pitch_rad":pitch,"roll_rad":roll,"heave_m":heave})
					var link_ok:bool=Track.apply_physical_linkage(model)
					model.drs_flap.rotation.x=drs
					var measured:Dictionary=measure_meshes(model,true)
					var conservative:Dictionary=measure_meshes(model,false)
					if link_ok and inside_bound(measured,conservative) and not neutral.is_empty() and int(measured.parts)==int(neutral.parts) and int(measured.vertices)==int(neutral.vertices):
						passes+=1;vertices+=int(measured.vertices)
						lo=lo.min(measured.lo);hi=hi.max(measured.hi)
						var rx:float=maxf(absf(float(conservative.lo.x)),absf(float(conservative.hi.x)))*float(model.scale.x)/half_width
						var rz:float=maxf(absf(float(conservative.lo.z)),absf(float(conservative.hi.z)))*float(model.scale.z)/half_length
						var ratio:float=maxf(rx,rz)
						conservative_ratio=maxf(conservative_ratio,ratio)
						if ratio<=1.0:fit+=1
					else:ok=false
	# Compare anchored half extents, not just the overall width/length.
	# A candidate uniform scale is diagnostic only: the centreline is
	# schematic, so corner/tangent geometry still needs a separate fix.
	var local_x:float=maxf(absf(lo.x),absf(hi.x));var local_z:float=maxf(absf(lo.z),absf(hi.z))
	var candidate_scale:float=minf(half_width/local_x,half_length/local_z)
	var neutral_size:Vector3=neutral.hi-neutral.lo if not neutral.is_empty() else Vector3.ZERO
	var result:Dictionary={"ok":ok and cases==54 and passes==54 and local_x>0.0 and local_z>0.0 and is_finite(candidate_scale) and candidate_scale>0.0,"cases":cases,"passed":passes,"parts":int(neutral.get("parts",0)),"vertices_per_model":int(neutral.get("vertices",0)),"vertices_measured":vertices,"neutral_width_local":neutral_size.x,"neutral_length_local":neutral_size.z,"neutral_height_local":neutral_size.y,"sampled_half_width_local":local_x,"sampled_half_length_local":local_z,"legacy_half_width_world":local_x*0.78,"legacy_half_length_world":local_z*0.78,"physical_half_width_world":half_width,"physical_half_length_world_min":half_length,"candidate_uniform_scale_sampled":candidate_scale,"width_overflow_ratio":local_x*0.78/half_width,"length_overflow_ratio":local_z*0.78/half_length}
	result["calibrated"]=calibrated
	result["fit"]=fit
	result["max_conservative_ratio"]=conservative_ratio
	result["root_scale"]=[float(model.scale.x),float(model.scale.y),float(model.scale.z)]
	model.free()
	return result

# Independent radial basis and original mesh radius certificate.
func dimensional_wheel_certificate(model:Node3D)->bool:
	if model.wheel_spins.size()!=4:return false
	if model.scale.distance_to(Vector3(0.39,0.54,0.54))>0.000001:return false
	for spin in model.wheel_spins:
		var pivot:Node3D=spin.get_parent()
		var radial:Basis=Basis.from_scale(model.scale)*pivot.transform.basis*spin.transform.basis
		var y:Vector3=radial.y;var z:Vector3=radial.z
		if absf(y.length()-0.6)>0.000001 or absf(z.length()-0.6)>0.000001 or absf(y.dot(z))>0.000001:return false
		if absf(float(pivot.position.y)-0.39)>0.000001:return false
		var tire:MeshInstance3D=spin.get_node_or_null("RoundedSlick")
		if tire==null or tire.mesh==null:return false
		var size:Vector3=tire.mesh.get_aabb().size
		if absf(float(size.y)*y.length()*0.5-0.222)>0.000001 or absf(float(size.z)*z.length()*0.5-0.222)>0.000001:return false
	return true

func dimension_restore_checks()->bool:
	var model=CarModel.new("#ffffff","Ferrari",1)
	model.scale=Vector3.ONE*0.78
	var original:Dictionary={}
	var parts:Array=[]
	collect_meshes(model.chassis,Transform3D.IDENTITY,parts)
	for spin in model.wheel_spins:collect_meshes(spin.get_parent(),Transform3D.IDENTITY,parts)
	for spin in model.wheel_spins:original[spin.get_instance_id()]=spin.get_parent().transform
	Track.apply_physical_dimensions(model)
	var ok:bool=dimensional_wheel_certificate(model)
	Track.apply_physical_dimensions(model)
	ok=ok and dimensional_wheel_certificate(model)
	Track.restore_physical_dimensions(model)
	ok=ok and model.scale==Vector3.ONE*0.78 and not model.has_meta(Track.PHYSICAL_DIMENSIONS_META)
	for spin in model.wheel_spins:ok=ok and spin.get_parent().transform==original[spin.get_instance_id()]
	var restored:Array=[]
	collect_meshes(model.chassis,Transform3D.IDENTITY,restored)
	for spin in model.wheel_spins:collect_meshes(spin.get_parent(),Transform3D.IDENTITY,restored)
	ok=ok and restored.size()==parts.size()
	for i in range(mini(restored.size(),parts.size())):ok=ok and restored[i].mesh==parts[i].mesh and restored[i].xf==parts[i].xf
	model.free()
	return ok

# Independent exhaustive support oracle using all 48 authored tread
# directions; no call to the production support function.
func expected_ground_anchor(distance_mm:float)->float:
	var phase:float=-distance_mm/370.0
	var support:float=0.0
	for i in range(48):
		support=maxf(support,-0.222*cos(TAU*float(i)/48.0+phase))
	return 0.061+support-0.2106

func ground_phase_checks()->Dictionary:
	var cases:int=0;var passed:int=0;var error_max:float=0.0
	for i in range(97):
		var distance:float=float(i)*TAU*370.0/96.0
		var y:float=Track.physical_ground_anchor_y(distance)
		var error:float=absf(y-expected_ground_anchor(distance))
		error_max=maxf(error_max,error);cases+=1
		if error<0.0000001 and y>=0.0719 and y<=0.0724001:passed+=1
	# Large unwrapped distance, paused sample, backward seek.
	var d:float=5793000.125
	var large:bool=absf(Track.physical_ground_anchor_y(d)-expected_ground_anchor(d))<0.0000001
	var same:float=Track.physical_ground_anchor_y(d)
	Track.physical_ground_anchor_y(0.0)
	large=large and same==Track.physical_ground_anchor_y(d)
	return {"cases":cases,"pass":passed,"max_error":error_max,"seek":large}

# Retrieve actual rendered asphalt triangles, excluding decorative
# paint, curb, finish line, and shoulder overlays. World coordinates.
func asphalt_triangles(track:Node3D)->PackedVector3Array:
	var surface:MeshInstance3D=track.course_root.get_node_or_null("Asphalt")
	var out:PackedVector3Array=[]
	if surface==null or surface.mesh==null:return out
	for vertex in surface.mesh.get_faces():out.append(surface.global_transform*vertex)
	return out

func asphalt_contains(p:Vector3,triangles:PackedVector3Array)->bool:
	var point:=Vector2(p.x,p.z)
	for i in range(0,triangles.size()-2,3):
		var a:=Vector2(triangles[i].x,triangles[i].z)
		var b:=Vector2(triangles[i+1].x,triangles[i+1].z)
		var c:=Vector2(triangles[i+2].x,triangles[i+2].z)
		if point.x<minf(a.x,minf(b.x,c.x))-0.0001 or point.x>maxf(a.x,maxf(b.x,c.x))+0.0001 or point.y<minf(a.y,minf(b.y,c.y))-0.0001 or point.y>maxf(a.y,maxf(b.y,c.y))+0.0001:continue
		var area:float=(b-a).cross(c-a)
		if absf(area)<0.0000001:continue
		var u:float=(b-a).cross(point-a)/area
		var v:float=(c-b).cross(point-b)/area
		var w:float=(a-c).cross(point-c)/area
		if minf(u,minf(v,w))>=-0.000001:return true
	return false

# Measure real tire surface vertices at the actual model transform.
# No idealized radius/AABB used to certify the lowest vertex.
func ground_mesh_certificate(model:Node3D,triangles:PackedVector3Array)->Dictionary:
	var wheels:int=0;var max_error:float=0.0;var outside:int=0
	if triangles.is_empty():return {"wheels":0,"max_error":0.0,"outside":4}
	for spin in model.wheel_spins:
		var tire:MeshInstance3D=spin.get_node_or_null("RoundedSlick")
		if tire==null or tire.mesh==null:continue
		var lowest:=Vector3(0,INF,0)
		var vertices:int=0
		for i in range(tire.mesh.get_surface_count()):
			var arrays:Array=tire.mesh.surface_get_arrays(i)
			if arrays.size()!=Mesh.ARRAY_MAX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:continue
			for vertex in arrays[Mesh.ARRAY_VERTEX]:
				var world:Vector3=tire.global_transform*vertex
				if world.y<lowest.y:lowest=world
				vertices+=1
		if vertices==0 or not lowest.is_finite():continue
		var error:float=absf(lowest.y-0.061)
		max_error=maxf(max_error,error)
		var inside:bool=asphalt_contains(lowest,triangles)
		if not inside:outside+=1
		if error<0.000002 and inside:wheels+=1
	return {"wheels":wheels,"max_error":max_error,"outside":outside}

# E-V2C3A: diagnostic signed separating-axis gap for projected
# rectangles. Positive = certified separation, negative = possible
# overlap, zero = tangent. Not triangle/mesh collision detection.
func rectangle(center:Vector2,forward:Vector2,lo:Vector2,hi:Vector2)->Dictionary:
	var lateral:=Vector2(-forward.y,forward.x)
	var midpoint:Vector2=(lo+hi)*0.5
	return {"center":center+lateral*midpoint.x-forward*midpoint.y,"forward":forward,"lateral":lateral,"half":(hi-lo)*0.5}

func sat_gap(a:Dictionary,b:Dictionary)->float:
	var gap:float=-INF
	var delta:Vector2=b.center-a.center
	for axis in [a.forward,a.lateral,b.forward,b.lateral]:
		var radius_a:float=absf(axis.dot(a.lateral))*a.half.x+absf(axis.dot(a.forward))*a.half.y
		var radius_b:float=absf(axis.dot(b.lateral))*b.half.x+absf(axis.dot(b.forward))*b.half.y
		gap=maxf(gap,absf(delta.dot(axis))-radius_a-radius_b)
	return gap

func sat_checks()->int:
	var count:int=0
	var a:Dictionary=rectangle(Vector2.ZERO,Vector2.RIGHT,Vector2(-0.54,-1.5),Vector2(0.54,1.5))
	for c in [
		[Vector2(3.1,0),Vector2.RIGHT,0.1],
		[Vector2(3,0),Vector2.RIGHT,0.0],
		[Vector2(2.9,0),Vector2.RIGHT,-0.1],
		[Vector2(0,1.18),Vector2.RIGHT,0.1],
		[Vector2(0,1.08),Vector2.RIGHT,0.0],
		[Vector2(0,0.98),Vector2.RIGHT,-0.1],
		[Vector2(2.14,0),Vector2.DOWN,0.1],
		[Vector2(2.04,0),Vector2.DOWN,0.0],
		[Vector2(1.94,0),Vector2.DOWN,-0.1]
	]:
		var b:Dictionary=rectangle(c[0],c[1],Vector2(-0.54,-1.5),Vector2(0.54,1.5))
		var gap:float=sat_gap(a,b)
		if absf(gap-float(c[2]))<0.000002 and absf(gap-sat_gap(b,a))<0.000002:count+=1
	return count

func physical_gap(a:Dictionary,b:Dictionary,lap:float)->float:
	var dx:float=absf(fposmod(float(b.distance_mm)-float(a.distance_mm)+lap*0.5,lap)-lap*0.5)
	var dy:float=absf(float(b.y_mm)-float(a.y_mm))
	return maxf(dx-Contact.LENGTH_MM,dy-Contact.WIDTH_MM)*0.0006

func nominal_projection(view,distance_mm:float,lane_mm:float)->Dictionary:
	var progress:float=distance_mm/view.total
	var direction:Vector2=(view.point(progress+0.0008)-view.point(progress-0.0008)).normalized()
	var center:Vector2=view.point(progress)+Vector2(-direction.y,direction.x)*lane_mm/1000.0
	# Remove the same origin as the actual track transform.
	var world:Vector2=(center-Vector2(550,450))*0.6
	return rectangle(world,direction,Vector2(-0.54,-1.5),Vector2(0.54,1.5))

# E-V2C3B1: compare three fixed, state-independent projections.
# The same nominal rectangle, coordinates and physical classification
# are used for all candidates. No pair-dependent repositioning.
const PROJECTION_CANDIDATES:Array[String]=["fixed_half_length","vertex_bisector","vertex_miter"]

func vertex_frame(view,index:int)->Dictionary:
	var n:int=view.points.size()
	var p:Vector2=view.points[index]
	var incoming:Vector2=(p-view.points[posmod(index-1,n)]).normalized()
	var outgoing:Vector2=(view.points[(index+1)%n]-p).normalized()
	var tangent:Vector2=(incoming+outgoing).normalized()
	if tangent.length_squared()<0.5:return {}
	var normal:=Vector2(-tangent.y,tangent.x)
	var side:=Vector2(-outgoing.y,outgoing.x)
	var denominator:float=normal.dot(side)
	if denominator<=0.5:return {}
	return {"direction":tangent,"normal":normal,"miter":normal/denominator}

func candidate_pose(view,distance_mm:float,lane_mm:float,kind:String)->Dictionary:
	var target:float=fposmod(distance_mm,view.total)
	var progress:float=target/view.total
	var direction:Vector2=Vector2.ZERO
	var offset:Vector2=Vector2.ZERO
	if kind=="fixed_half_length":
		# Constant physical distance rather than fraction of lap.
		var span:float=2500.0/view.total
		direction=(view.point(progress+span)-view.point(progress-span)).normalized()
		offset=Vector2(-direction.y,direction.x)
	elif kind in ["vertex_bisector","vertex_miter"]:
		var i:int=clampi(view.lengths.bsearch(target,true)-1,0,view.points.size()-1)
		var j:int=(i+1)%view.points.size()
		var finish:float=view.total if j==0 else float(view.lengths[j])
		var u:float=clampf((target-float(view.lengths[i]))/(finish-float(view.lengths[i])),0.0,1.0)
		var a:Dictionary=vertex_frame(view,i);var b:Dictionary=vertex_frame(view,j)
		if a.is_empty() or b.is_empty():return {}
		direction=Vector2(a.direction).lerp(Vector2(b.direction),u).normalized()
		if kind=="vertex_miter":
			offset=Vector2(a.miter).lerp(Vector2(b.miter),u)
		else:
			offset=Vector2(-direction.y,direction.x)
	else:return {}
	var center:Vector2=view.point(progress)+offset*lane_mm/1000.0
	if not center.is_finite() or not direction.is_finite() or direction.length_squared()<0.5:return {}
	return {"center":center,"direction":direction}

func candidate_rectangle(view,distance_mm:float,lane_mm:float,kind:String)->Dictionary:
	var pose:Dictionary=candidate_pose(view,distance_mm,lane_mm,kind)
	if pose.is_empty():return {}
	return rectangle((Vector2(pose.center)-Vector2(550,450))*0.6,pose.direction,Vector2(-0.54,-1.5),Vector2(0.54,1.5))

func candidate_reports()->Dictionary:
	var result:Dictionary={}
	for kind in PROJECTION_CANDIDATES:result[kind]=pair_report()
	return result

# Flat unwrapped physical chart is a mathematical reference, NOT a
# proposed road renderer. It must match the solver's rectangle gap.
func chart_gap(a:Dictionary,b:Dictionary,lap:float)->float:
	var dx:float=fposmod(float(b.distance_mm)-float(a.distance_mm)+lap*0.5,lap)-lap*0.5
	var dy:float=float(b.y_mm)-float(a.y_mm)
	var ra:Dictionary=rectangle(Vector2.ZERO,Vector2.RIGHT,Vector2(-0.54,-1.5),Vector2(0.54,1.5))
	var rb:Dictionary=rectangle(Vector2(dx,dy)*0.0006,Vector2.RIGHT,Vector2(-0.54,-1.5),Vector2(0.54,1.5))
	return sat_gap(ra,rb)

func compare_candidates(reports:Dictionary,view,a:Dictionary,b:Dictionary)->bool:
	var physical:float=physical_gap(a,b,view.total)
	if absf(chart_gap(a,b,view.total)-physical)>0.000002:return false
	for kind in PROJECTION_CANDIDATES:
		var ra:Dictionary=candidate_rectangle(view,float(a.distance_mm),float(a.y_mm),kind)
		var rb:Dictionary=candidate_rectangle(view,float(b.distance_mm),float(b.y_mm),kind)
		if ra.is_empty() or rb.is_empty():return false
		var gap:float=sat_gap(ra,rb)
		if not is_finite(gap):return false
		record_pair(reports[kind],physical,gap)
	return true

# Both sides of every vertex, all three lanes, including the seam.
# Measure continuity rather than only looking at collision counts.
func candidate_continuity(view)->Dictionary:
	var result:Dictionary={}
	for kind in PROJECTION_CANDIDATES:
		var cases:int=0;var max_jump:float=0.0;var max_turn:float=0.0
		for start in view.lengths:
			for lane in [-2200.0,0.0,2200.0]:
				var a:Dictionary=candidate_pose(view,float(start)-1.0,lane,kind)
				var b:Dictionary=candidate_pose(view,float(start)+1.0,lane,kind)
				if a.is_empty() or b.is_empty():continue
				cases+=1
				max_jump=maxf(max_jump,Vector2(a.center).distance_to(Vector2(b.center))*0.6)
				max_turn=maxf(max_turn,absf(Vector2(a.direction).angle_to(Vector2(b.direction))))
		result[kind]={"cases":cases,"max_jump_world":max_jump,"max_turn_rad":max_turn}
	return result

# E-V2C3B2: piecewise-affine image of the complete physical envelope.
# This is a chart-space geometry reference, not a rigid mesh pose.
# Use a closed strip covering all lane centers +/-2200 mm and the
# physical half-width 900 mm. Shared cross sections include the seam.
const CHART_HALF_MM:float=3100.0
const CHART_EPS:float=0.0006

func strip_cells(view)->Array:
	var sections:Array=[]
	for i in range(view.points.size()):
		var frame:Dictionary=vertex_frame(view,i)
		if frame.is_empty():return []
		var center:Vector2=(view.points[i]-Vector2(550,450))*0.6
		var normal:Vector2=Vector2(frame.miter)*(CHART_HALF_MM*0.0006)
		sections.append([center-normal,center+normal])
	var cells:Array=[]
	for i in range(sections.size()):
		var j:int=(i+1)%sections.size()
		var polygon:=PackedVector2Array([sections[i][0],sections[j][0],sections[j][1],sections[i][1]])
		cells.append(polygon)
	return cells

# All SAT operands use actual world-space polygon edges. Positive
# gap means separation; negative means interiors overlap.
func polygon_gap(a:PackedVector2Array,b:PackedVector2Array)->float:
	var gap:float=-INF
	for polygon in [a,b]:
		for i in range(polygon.size()):
			var edge:Vector2=polygon[(i+1)%polygon.size()]-polygon[i]
			if edge.length_squared()<0.000000000001:continue
			var axis:=Vector2(-edge.y,edge.x).normalized()
			var al:float=INF;var ah:float=-INF;var bl:float=INF;var bh:float=-INF
			# Relative origin reduces cancellation on distant cells.
			var origin:Vector2=a[0]
			for vertex in a:
				var d:float=(vertex-origin).dot(axis)
				al=minf(al,d);ah=maxf(ah,d)
			for vertex in b:
				var d:float=(vertex-origin).dot(axis)
				bl=minf(bl,d);bh=maxf(bh,d)
			gap=maxf(gap,maxf(bl-ah,al-bh))
	return gap

func strip_certificate(cells:Array)->Dictionary:
	var convex:int=0;var pairs:int=0;var overlaps:int=0;var max_overlap:float=0.0
	var boxes:Array=[]
	for polygon in cells:
		var positive:bool=true
		var box:=Rect2(polygon[0],Vector2.ZERO)
		for i in range(4):
			var a:Vector2=polygon[(i+1)%4]-polygon[i]
			var b:Vector2=polygon[(i+2)%4]-polygon[(i+1)%4]
			positive=positive and a.cross(b)>0.000001
			box=box.expand(polygon[i])
		if positive:convex+=1
		boxes.append(box)
	for i in range(cells.size()):
		for j in range(i+1,cells.size()):
			pairs+=1
			if not boxes[i].intersects(boxes[j],true):continue
			var gap:float=polygon_gap(cells[i],cells[j])
			if gap < -CHART_EPS:
				overlaps+=1;max_overlap=maxf(max_overlap,-gap)
	return {"cells":cells.size(),"convex":convex,"pairs":pairs,"overlaps":overlaps,"max_overlap_world":max_overlap}

# Clip a normalized chart rectangle against the diagonal v=u.
# Each resulting piece lies entirely in one affine triangle.
func clip_diagonal(poly:PackedVector2Array,lower:bool)->PackedVector2Array:
	var result:=PackedVector2Array()
	for i in range(poly.size()):
		var a:Vector2=poly[i];var b:Vector2=poly[(i+1)%poly.size()]
		var da:float=float(a.x-a.y)*(1.0 if lower else -1.0)
		var db:float=float(b.x-b.y)*(1.0 if lower else -1.0)
		if da>=0.0:result.append(a)
		if (da<0.0 and db>0.0) or (da>0.0 and db<0.0):
			result.append(a.lerp(b,da/(da-db)))
	return result

func chart_piece(poly:PackedVector2Array,cell:PackedVector2Array,lower:bool)->PackedVector2Array:
	var result:=PackedVector2Array()
	if poly.size()<3:return result
	var area:float=0.0
	for i in range(poly.size()):area+=poly[i].cross(poly[(i+1)%poly.size()])
	if absf(area)<0.000000000001:return result
	for q in poly:
		var u:float=q.x;var v:float=q.y
		# Same diagonal and shared vertices on either triangle.
		var point:Vector2=cell[0]+(cell[1]-cell[0])*(u-v)+(cell[2]-cell[0])*v if lower else cell[0]+(cell[2]-cell[0])*u+(cell[3]-cell[0])*(v-u)
		result.append(point)
	return result

func curved_footprint(view,cells:Array,distance_mm:float,lane_mm:float)->Array:
	var pieces:Array=[]
	if cells.size()!=view.lengths.size() or absf(lane_mm)+900.0>CHART_HALF_MM+0.000001:return []
	var low:float=fposmod(distance_mm-2500.0,view.total)
	var left:float=5000.0
	var v0:float=(lane_mm-900.0+CHART_HALF_MM)/(2.0*CHART_HALF_MM)
	var v1:float=(lane_mm+900.0+CHART_HALF_MM)/(2.0*CHART_HALF_MM)
	var i:int=clampi(view.lengths.bsearch(low,true)-1,0,view.lengths.size()-1)
	var count:int=0
	while left>0.0000001 and count<=cells.size():
		count+=1
		var j:int=(i+1)%cells.size()
		var start:float=view.lengths[i]
		var finish:float=view.total if j==0 else float(view.lengths[j])
		var step:float=minf(left,finish-low)
		if step>0.0000001:
			var u0:float=(low-start)/(finish-start)
			var u1:float=(low+step-start)/(finish-start)
			var rect:=PackedVector2Array([Vector2(u0,v0),Vector2(u1,v0),Vector2(u1,v1),Vector2(u0,v1)])
			for lower in [true,false]:
				var piece:PackedVector2Array=chart_piece(clip_diagonal(rect,lower),cells[i],lower)
				if not piece.is_empty():pieces.append(piece)
			left-=step
		i=j;low=float(view.lengths[i])
	if left>0.0000001:return []
	return pieces

func footprint_gap(a:Array,b:Array)->float:
	var gap:float=INF
	for pa in a:
		for pb in b:gap=minf(gap,polygon_gap(pa,pb))
	return gap

func curved_compare(report:Dictionary,view,cells:Array,a:Dictionary,b:Dictionary)->bool:
	var fa:Array=curved_footprint(view,cells,float(a.distance_mm),float(a.y_mm))
	var fb:Array=curved_footprint(view,cells,float(b.distance_mm),float(b.y_mm))
	if fa.is_empty() or fb.is_empty():return false
	var physical:float=physical_gap(a,b,view.total)
	var visual:float=footprint_gap(fa,fb)
	if not is_finite(visual):return false
	record_pair(report,physical,visual)
	report.pieces+=fa.size()+fb.size()
	# For physical overlap, union pieces must overlap in their interiors;
	# for separation, no touching/interior overlap is accepted.
	if physical < -CHART_EPS and visual >= -CHART_EPS:report.missed_overlap+=1
	if physical > CHART_EPS and visual <= CHART_EPS:report.missed_separation+=1
	return true

func curved_report()->Dictionary:
	var report:Dictionary=pair_report()
	report.pieces=0;report.missed_overlap=0;report.missed_separation=0
	return report

func curved_equivalent(report:Dictionary)->bool:
	return int(report.separated_projected_overlap)==0 and int(report.touching_projected_gap)==0 and int(report.touching_projected_overlap)==0 and int(report.missed_overlap)==0 and int(report.missed_separation)==0

func pair_report()->Dictionary:
	return {"pairs":0,"physical_separated":0,"physical_touching":0,"physical_overlap":0,"separated_projected_overlap":0,"touching_projected_gap":0,"touching_projected_overlap":0,"max_false_overlap_world":0.0,"max_contact_gap_world":0.0,"min_projected_gap_world":0.0}

func record_pair(report:Dictionary,physical:float,visual:float)->void:
	report.pairs+=1
	report.min_projected_gap_world=minf(float(report.min_projected_gap_world),visual)
	# 1 mm in physical coordinates, 0.0006 world; larger than
	# the float32 position error of the normalized schematic route.
	const EPS:float=0.0006
	if physical>EPS:
		report.physical_separated+=1
		if visual < -EPS:
			report.separated_projected_overlap+=1
			report.max_false_overlap_world=maxf(float(report.max_false_overlap_world),-visual)
	elif physical < -EPS:
		report.physical_overlap+=1
	else:
		report.physical_touching+=1
		if visual>EPS:
			report.touching_projected_gap+=1
			report.max_contact_gap_world=maxf(float(report.max_contact_gap_world),visual)
		elif visual < -EPS:report.touching_projected_overlap+=1

# Sweep EVERY route vertex, including the periodic seam, using
# synthetic rear and side pairs at contact, +/-100mm from contact.
# These are coordinate mapping tests, not extra solver collisions.
func route_pair_audit(view)->Dictionary:
	var report:Dictionary=pair_report()
	var alternatives:Dictionary=candidate_reports();var valid:bool=true
	var cells:Array=strip_cells(view);var curved:Dictionary=curved_report()
	for start in view.lengths:
		for lane in [-1000.0,0.0,1000.0]:
			for delta in [-100.0,0.0,100.0]:
				var a:Dictionary={"distance_mm":float(start)-2500.0,"y_mm":lane}
				var b:Dictionary={"distance_mm":float(start)+2500.0+delta,"y_mm":lane}
				record_pair(report,physical_gap(a,b,view.total),sat_gap(nominal_projection(view,a.distance_mm,a.y_mm),nominal_projection(view,b.distance_mm,b.y_mm)))
				if not compare_candidates(alternatives,view,a,b):valid=false
				if not curved_compare(curved,view,cells,a,b):valid=false
			for delta in [-100.0,0.0,100.0]:
				var a:Dictionary={"distance_mm":float(start),"y_mm":lane-900.0}
				var b:Dictionary={"distance_mm":float(start)+1000.0,"y_mm":lane+900.0+delta}
				record_pair(report,physical_gap(a,b,view.total),sat_gap(nominal_projection(view,a.distance_mm,a.y_mm),nominal_projection(view,b.distance_mm,b.y_mm)))
				if not compare_candidates(alternatives,view,a,b):valid=false
				if not curved_compare(curved,view,cells,a,b):valid=false
	report["alternatives"]=alternatives;report["candidate_valid"]=valid
	report["continuity"]=candidate_continuity(view)
	report["curved"]=curved;report["strip"]=strip_certificate(cells)
	return report

# Actual solver event times over the existing controlled 30-tick
# dry/wet previews. Read only; never reposition cars to force contact.
func live_event_audit(ui,view)->Dictionary:
	var report:Dictionary=pair_report()
	report.ticks=0;report.impulses=0;report.rear=0;report.side=0;report.valid=true
	var alternatives:Dictionary=candidate_reports()
	var cells:Array=strip_cells(view);var curved:Dictionary=curved_report()
	for weather in ["Seco","Chuva intensa"]:
		var k=ui.make_physical_preview(weather)
		if k==null:report.valid=false;continue
		for tick in range(30):
			if not k.step_tick():report.valid=false;break
			report.ticks+=1
			var h:Dictionary=k.state[Planar.KEY].last
			var before:String=k.sporting_hash()
			var bytes:PackedByteArray=var_to_bytes(h)
			for event in h.events:
				for impulse in event.impulses:
					var a:Dictionary=Planar.sample_motion(h,int(impulse.a_id),float(event.time_s))
					var b:Dictionary=Planar.sample_motion(h,int(impulse.b_id),float(event.time_s))
					if a.is_empty() or b.is_empty():report.valid=false;continue
					report.impulses+=1
					if str(impulse.axis)=="vx_mm_s":report.rear+=1
					elif str(impulse.axis)=="vy_mm_s":report.side+=1
					else:report.valid=false
					var physical:float=physical_gap(a,b,view.total)
					var projected:float=sat_gap(nominal_projection(view,a.distance_mm,a.y_mm),nominal_projection(view,b.distance_mm,b.y_mm))
					if absf(physical)>0.0006 or not is_finite(projected):report.valid=false
					record_pair(report,physical,projected)
					if not compare_candidates(alternatives,view,a,b):report.valid=false
					if not curved_compare(curved,view,cells,a,b):report.valid=false
			if before!=k.sporting_hash() or bytes!=var_to_bytes(k.state[Planar.KEY].last):report.valid=false
	report["alternatives"]=alternatives;report["curved"]=curved
	return report

func rendered_pair_audit(rows:Array,models:Dictionary,lap:float)->Dictionary:
	var report:Dictionary=pair_report()
	var rects:Array=[];var samples:Array=[]
	for row in rows:
		var model:Node3D=models.get(int(row.id))
		if not is_instance_valid(model):return {}
		var bounds:Dictionary=measure_meshes(model,false)
		if bounds.is_empty():return {}
		var lo:=Vector2(float(bounds.lo.x)*model.scale.x,float(bounds.lo.z)*model.scale.z)
		var hi:=Vector2(float(bounds.hi.x)*model.scale.x,float(bounds.hi.z)*model.scale.z)
		var forward:=Vector2(-model.transform.basis.z.x,-model.transform.basis.z.z).normalized()
		rects.append(rectangle(Vector2(model.position.x,model.position.z),forward,lo,hi))
		samples.append({"distance_mm":row.physical_distance_mm,"y_mm":float(row.race_lane)*1000.0})
	for i in range(samples.size()):
		for j in range(i+1,samples.size()):
			record_pair(report,physical_gap(samples[i],samples[j],lap),sat_gap(rects[i],rects[j]))
	return report

# E-V2C3C1: exact-event native mesh geometry. Convex hulls of actual
# projected vertices are conservative: separated hulls prove that
# mesh projections are disjoint; overlapping hulls are inconclusive.
# No hull result is labelled a triangle-level collision.
func vertex_hull(model:Node3D)->Dictionary:
	var parts:Array=[]
	collect_meshes(model.chassis,Transform3D.IDENTITY,parts)
	for wheel in model.wheel_spins:collect_meshes(wheel.get_parent(),Transform3D.IDENTITY,parts)
	var points:=PackedVector2Array()
	for part in parts:
		var mesh:Mesh=part.mesh
		var xf:Transform3D=model.transform*part.xf
		for i in range(mesh.get_surface_count()):
			var arrays:Array=mesh.surface_get_arrays(i)
			if arrays.size()!=Mesh.ARRAY_MAX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:return {}
			for vertex in arrays[Mesh.ARRAY_VERTEX]:
				var v:Vector3=xf*vertex
				if not v.is_finite():return {}
				points.append(Vector2(v.x,v.z))
	if points.size()!=18988 or parts.size()!=98:return {}
	var hull:PackedVector2Array=Geometry2D.convex_hull(points)
	if hull.size()>1 and hull[0]==hull[-1]:hull.remove_at(hull.size()-1)
	if hull.size()<3:return {}
	return {"hull":hull,"vertices":points.size()}

func rigid_bound(model:Node3D)->Dictionary:
	var bounds:Dictionary=measure_meshes(model,false)
	if bounds.is_empty():return {}
	var lo:=Vector2(float(bounds.lo.x)*model.scale.x,float(bounds.lo.z)*model.scale.z)
	var hi:=Vector2(float(bounds.hi.x)*model.scale.x,float(bounds.hi.z)*model.scale.z)
	var direction:=Vector2(-model.transform.basis.z.x,-model.transform.basis.z.z).normalized()
	return rectangle(Vector2(model.position.x,model.position.z),direction,lo,hi)

func hull_inside_rectangle(hull:PackedVector2Array,rect:Dictionary)->bool:
	for p in hull:
		var d:Vector2=p-Vector2(rect.center)
		if absf(d.dot(rect.lateral))>float(rect.half.x)+0.0002 or absf(d.dot(rect.forward))>float(rect.half.y)+0.0002:return false
	return true

# Isolated swept geometry oracle. Preserve the earlier exact-event
# static certificates and compare a counterfactual fixed-orientation
# translation against independent SAT bisection. Never replay it as a
# real post-impact trajectory.
func shifted_polygon(poly:PackedVector2Array,offset:Vector2)->PackedVector2Array:
	var out:=PackedVector2Array()
	for p in poly:out.append(p+offset)
	return out

func square_at(center:Vector2)->PackedVector2Array:
	return shifted_polygon(PackedVector2Array([Vector2(-1,-1),Vector2(1,-1),Vector2(1,1),Vector2(-1,1)]),center)

func rigid_sweep_cases()->Dictionary:
	var a:PackedVector2Array=square_at(Vector2.ZERO)
	var cases:Array=[
		[Vector2(4,0),Vector2(-10,0),Vector2.ZERO,0.2,"CONTACT",0.2],
		[Vector2(0,4),Vector2(0,-10),Vector2.ZERO,1.0,"CONTACT",0.2],
		[Vector2(4,4),Vector2(-10,0),Vector2.ZERO,1.0,"NO_CONTACT",1.0],
		[Vector2(4,0),Vector2.ZERO,Vector2(-16,0),1.0,"CONTACT",0.5],
		[Vector2(4,0),Vector2(10,0),Vector2.ZERO,1.0,"NO_CONTACT",1.0],
		[Vector2(1,0),Vector2.ZERO,Vector2.ZERO,1.0,"INITIAL_OVERLAP",0.0],
		[Vector2(2,0),Vector2.ZERO,Vector2.ZERO,1.0,"CONTACT",0.0],
		[Vector2(3,0),Vector2(-4,0),Vector2(8,0),1.0,"CONTACT",0.5],
		[Vector2(4,0),Vector2(-12,0),Vector2(16,0),1.0,"CONTACT",(12.0-sqrt(80.0))/16.0],
		[Vector2(4,0),Vector2(-20,0),Vector2.ZERO,1.0,"CONTACT",0.1],
		[Vector2(4,4),Vector2(-4,-4),Vector2.ZERO,1.0,"CONTACT",0.5],
		[Vector2(4,0),Vector2(-10,0),Vector2.ZERO,0.19,"NO_CONTACT",0.19]
	]
	var passed:int=0;var max_error:float=0.0
	for c in cases:
		var b:PackedVector2Array=square_at(c[0])
		var before:PackedByteArray=var_to_bytes([a,b])
		var h:Dictionary=RigidSweep.sweep(a,b,c[1],c[2],c[3])
		var reverse:Dictionary=RigidSweep.sweep(b,a,-Vector2(c[1]),-Vector2(c[2]),c[3])
		var error:float=absf(float(h.get("time_s",-10))-float(c[5]))
		max_error=maxf(max_error,error)
		if h.get("status")==c[4] and reverse.get("status")==c[4] and error<0.00000001 and absf(float(reverse.get("time_s",-10))-float(c[5]))<0.00000001 and before==var_to_bytes([a,b]):passed+=1
	var invalid:int=0
	for polygon in [PackedVector2Array(),PackedVector2Array([Vector2.ZERO,Vector2.RIGHT,Vector2(0.5,0.2),Vector2.ONE,Vector2.DOWN]),PackedVector2Array([Vector2.ZERO,Vector2.ONE,Vector2.RIGHT,Vector2.DOWN])]:
		if RigidSweep.sweep(a,polygon,Vector2.ZERO,Vector2.ZERO,0.2).status=="INVALID":invalid+=1
	if RigidSweep.sweep(a,a,Vector2.ZERO,Vector2.ZERO,-0.1).status=="INVALID":invalid+=1
	return {"cases":cases.size(),"passed":passed,"invalid":invalid,"max_time_error":max_error}

func rigid_counterfactual(ha:PackedVector2Array,hb:PackedVector2Array)->Dictionary:
	# Work in a shared local origin to minimize float32 cancellation.
	var a:PackedVector2Array=shifted_polygon(ha,-ha[0])
	var b:PackedVector2Array=shifted_polygon(hb,-ha[0])
	var ca:=Vector2.ZERO;var cb:=Vector2.ZERO
	for v in a:ca+=v
	for v in b:cb+=v
	ca/=float(a.size());cb/=float(b.size())
	var static_test:Dictionary=RigidSweep.sweep(a,b,Vector2.ZERO,Vector2.ZERO,0.2)
	# A hypothetical translation between convex interior centroids
	# guarantees terminal overlap. This is NOT a physics trajectory.
	var velocity:Vector2=(ca-cb)/0.2
	if polygon_gap(a,b)<=0.0006 or polygon_gap(a,shifted_polygon(b,velocity*0.2))>=-0.0006:return {}
	var hit:Dictionary=RigidSweep.sweep(a,b,velocity,Vector2.ZERO,0.2)
	if static_test.status!="NO_CONTACT" or hit.status!="CONTACT":return {}
	var lo:float=0.0;var hi:float=0.2
	for i in range(40):
		var mid:float=(lo+hi)*0.5
		if polygon_gap(a,shifted_polygon(b,velocity*mid))>0.0:lo=mid
		else:hi=mid
	var error:float=absf(float(hit.time_s)-hi)
	var valid:bool=error<0.000002 and float(hit.time_s)>0.0 and float(hit.time_s)<0.2 and absf(float(hit.gap))<0.000001 and float(hit.normal_speed)<0.0
	return {"valid":valid,"time_s":hit.time_s,"oracle_time_s":hi,"error_s":error}

# Derive each component independently; preserve all original vertices
# and component identities. The projected union remains conservative
# for 3D contact and is not the same as the union of actual triangles.
func component_hulls(model:Node3D,origin:Vector2)->Dictionary:
	var parts:Array=[]
	collect_meshes(model.chassis,Transform3D.IDENTITY,parts)
	for spin in model.wheel_spins:collect_meshes(spin.get_parent(),Transform3D.IDENTITY,parts)
	var result:Array=[];var vertices:int=0
	for i in range(parts.size()):
		var part:Dictionary=parts[i]
		var mesh:Mesh=part.mesh
		var xf:Transform3D=model.transform*part.xf
		var points:=PackedVector2Array()
		var min_y:float=INF;var max_y:float=-INF
		for surface in range(mesh.get_surface_count()):
			var arrays:Array=mesh.surface_get_arrays(surface)
			if arrays.size()!=Mesh.ARRAY_MAX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:return {}
			for vertex in arrays[Mesh.ARRAY_VERTEX]:
				var v:Vector3=xf*vertex
				if not v.is_finite():return {}
				points.append(Vector2(v.x,v.z)-origin)
				min_y=minf(min_y,float(v.y));max_y=maxf(max_y,float(v.y))
		vertices+=points.size()
		var hull:PackedVector2Array=Geometry2D.convex_hull(points)
		if hull.size()>1 and hull[0]==hull[-1]:hull.remove_at(hull.size()-1)
		if not RigidSweep.convex(hull):return {}
		result.append({"id":i,"poly":hull,"min_y":min_y,"max_y":max_y})
	if result.size()!=98 or vertices!=18988:return {}
	return {"parts":result,"vertices":vertices}

# Independent linear swept SAT oracle: intersect time intervals on
# every axis. No production root function or broad-phase culling.
func linear_component_time(a:PackedVector2Array,b:PackedVector2Array,v:Vector2,duration:float)->float:
	var enter:float=0.0;var leave:float=duration
	for p in [a,b]:
		for i in range(p.size()):
			var edge:Vector2=p[(i+1)%p.size()]-p[i]
			var axis:=Vector2(-edge.y,edge.x).normalized()
			var ia:float=INF;var ja:float=-INF;var ib:float=INF;var jb:float=-INF
			for vertex in a:
				var d:float=vertex.dot(axis);ia=minf(ia,d);ja=maxf(ja,d)
			for vertex in b:
				var d:float=vertex.dot(axis);ib=minf(ib,d);jb=maxf(jb,d)
			var speed:float=v.dot(axis)
			if absf(speed)<0.000000001:
				if jb<ia or ib>ja:return INF
			else:
				var t0:float=(ia-jb)/speed;var t1:float=(ja-ib)/speed
				enter=maxf(enter,minf(t0,t1));leave=minf(leave,maxf(t0,t1))
				if enter>leave:return INF
	return enter

func compound_oracle(a:Array,b:Array,v:Vector2,duration:float)->float:
	var earliest:float=INF
	for pa in a:
		for pb in b:
			earliest=minf(earliest,linear_component_time(pa.poly,pb.poly,v,duration))
	return earliest

func compound_cases()->Dictionary:
	var a:Array=[{"id":10,"poly":square_at(Vector2(0,-3))},{"id":20,"poly":square_at(Vector2(0,3))}]
	var b:Array=[{"id":30,"poly":square_at(Vector2(4,0))}]
	var passed:int=0
	var h:Dictionary=Compound.sweep(a,b,Vector2(-10,0),Vector2.ZERO,0.8)
	if h.status=="NO_CONTACT" and int(h.checked)+int(h.culled)==2:passed+=1
	b=[{"id":30,"poly":square_at(Vector2(4,-3))}]
	h=Compound.sweep(a,b,Vector2(-10,0),Vector2.ZERO,0.8)
	if h.status=="CONTACT" and absf(float(h.time_s)-0.2)<0.00000001 and h.hits.size()==1 and int(h.hits[0].a_id)==10:passed+=1
	h=Compound.sweep(a,b,Vector2.ZERO,Vector2(-16,0),0.8)
	if h.status=="CONTACT" and absf(float(h.time_s)-0.5)<0.00000001:passed+=1
	b.append({"id":40,"poly":square_at(Vector2(4,3))})
	h=Compound.sweep(a,b,Vector2(-10,0),Vector2.ZERO,0.8)
	if h.status=="CONTACT" and h.hits.size()==2 and int(h.hits[0].a_id)==10 and int(h.hits[1].a_id)==20:passed+=1
	var reverse_a:Array=a.duplicate();reverse_a.reverse()
	var reverse_b:Array=b.duplicate();reverse_b.reverse()
	if var_to_bytes(h)==var_to_bytes(Compound.sweep(reverse_a,reverse_b,Vector2(-10,0),Vector2.ZERO,0.8)):passed+=1
	h=Compound.sweep(a,[{"id":50,"poly":square_at(Vector2(0,-3))}],Vector2.ZERO,Vector2.ZERO,0.2)
	if h.status=="INITIAL_OVERLAP" and float(h.time_s)==0.0:passed+=1
	# Acceleration reverses direction inside the horizon: endpoint
	# displacement is zero, yet the swept AABB must retain the pair.
	h=Compound.sweep(a,[{"id":60,"poly":square_at(Vector2(3,-3))}],Vector2(-4,0),Vector2(8,0),1.0)
	if h.status=="CONTACT" and absf(float(h.time_s)-0.5)<0.00000001:passed+=1
	var invalid:int=0
	if Compound.sweep([],b,Vector2.ZERO,Vector2.ZERO,0.2).status=="INVALID":invalid+=1
	if Compound.sweep([a[0],a[0]],b,Vector2.ZERO,Vector2.ZERO,0.2).status=="INVALID":invalid+=1
	if Compound.sweep(a,b,Vector2.ZERO,Vector2.ZERO,-0.2).status=="INVALID":invalid+=1
	return {"cases":7,"passed":passed,"invalid":invalid}

# Independent static union oracle: transform every component at the
# sampled instant, then independently check all overlapping AABBs.
# A sampled witness alone is never used to certify continuous absence.
func static_component_union(a:Array,b:Array,offset:Vector2,v:Vector2,wa:float,wb:float,t:float,prisms:bool=false)->bool:
	var left:Array=[];var right:Array=[]
	for part in a:
		var poly:PackedVector2Array=rotated_polygon(part.poly,wa*t,Vector2.ZERO)
		var box:=Rect2(poly[0],Vector2.ZERO)
		for point in poly:box=box.expand(point)
		left.append({"poly":poly,"box":box,"min_y":part.get("min_y",0.0),"max_y":part.get("max_y",0.0)})
	for part in b:
		var poly:PackedVector2Array=rotated_polygon(part.poly,wb*t,offset+v*t)
		var box:=Rect2(poly[0],Vector2.ZERO)
		for point in poly:box=box.expand(point)
		right.append({"poly":poly,"box":box,"min_y":part.get("min_y",0.0),"max_y":part.get("max_y",0.0)})
	for pa in left:
		for pb in right:
			if prisms and (float(pa.max_y)<float(pb.min_y) or float(pb.max_y)<float(pa.min_y)):continue
			if not pa.box.grow(0.000001).intersects(pb.box,true):continue
			if polygon_gap(pa.poly,pb.poly)<=0.0:return true
	return false

func local_components(parts:Array,pivot:Vector2)->Array:
	var out:Array=[]
	for part in parts:
		var copy:Dictionary=part.duplicate();copy.poly=shifted_polygon(part.poly,-pivot);out.append(copy)
	return out

func rotating_compound_cases()->Dictionary:
	var a:Array=[{"id":10,"poly":square_at(Vector2(0,-3))},{"id":20,"poly":square_at(Vector2(0,3))}]
	var b:Array=[{"id":30,"poly":square_at(Vector2(0,-3))},{"id":40,"poly":square_at(Vector2(0,3))}]
	var passed:int=0
	var h:Dictionary=RotatingCompound.sweep(a,b,Vector2(4,0),Vector2(-10,0),Vector2.ZERO,0.0,0.0,0.8)
	if h.status=="CONTACT_BRACKET" and float(h.lower_s)<=0.200000001 and float(h.upper_s)>=0.199999999 and float(h.upper_s)-float(h.lower_s)<0.000002 and h.hits.size()==2 and int(h.hits[0].a_id)==10 and int(h.hits[1].a_id)==20:passed+=1
	var ra:Array=a.duplicate();ra.reverse()
	var rb:Array=b.duplicate();rb.reverse()
	if var_to_bytes(h)==var_to_bytes(RotatingCompound.sweep(ra,rb,Vector2(4,0),Vector2(-10,0),Vector2.ZERO,0.0,0.0,0.8)):passed+=1
	if RotatingCompound.sweep(a,[{"id":50,"poly":square_at(Vector2.ZERO)}],Vector2(4,0),Vector2(-10,0),Vector2.ZERO,0.0,0.0,0.8).status=="NO_CONTACT":passed+=1
	var bar:=PackedVector2Array([Vector2(-2,-0.25),Vector2(2,-0.25),Vector2(2,0.25),Vector2(-2,0.25)])
	var wide:=PackedVector2Array([Vector2(-3,-1),Vector2(3,-1),Vector2(3,1),Vector2(-3,1)])
	var expected:float=(asin(1.5/sqrt(4.0625))-atan2(0.25,2.0))/2.0
	h=RotatingCompound.sweep([{"id":1,"poly":wide}],[{"id":2,"poly":bar}],Vector2(0,2.5),Vector2.ZERO,Vector2.ZERO,0.0,2.0,1.0)
	if h.status=="CONTACT_BRACKET" and float(h.lower_s)<=expected and float(h.upper_s)>=expected and float(h.upper_s)-float(h.lower_s)<0.000002:passed+=1
	h=RotatingCompound.sweep(a,b,Vector2(0.5,0),Vector2.ZERO,Vector2.ZERO,0.0,0.2,0.2)
	if h.status=="INITIAL_OVERLAP" and float(h.upper_s)==0.0:passed+=1
	var tiny:=PackedVector2Array([Vector2(0,0),Vector2(0.001,0),Vector2(0.001,0.001),Vector2(0,0.001)])
	var small:Array=[{"id":1,"poly":tiny}]
	if RotatingCompound.sweep(small,small,Vector2(0.001000005,0),Vector2.ZERO,Vector2.ZERO,0.0,0.0,0.0).status=="UNRESOLVED":passed+=1
	h=RotatingCompound.sweep(a,b,Vector2(4,0),Vector2.ZERO,Vector2(-16,0),0.0,0.0,0.8)
	if h.status=="CONTACT_BRACKET" and float(h.lower_s)<=0.500000001 and float(h.upper_s)>=0.499999999 and float(h.upper_s)-float(h.lower_s)<0.000002:passed+=1
	var invalid:int=0
	if RotatingCompound.sweep([],b,Vector2.ZERO,Vector2.ZERO,Vector2.ZERO,0.0,0.0,0.2).status=="INVALID":invalid+=1
	if RotatingCompound.sweep([a[0],a[0]],b,Vector2.ZERO,Vector2.ZERO,Vector2.ZERO,0.0,0.0,0.2).status=="INVALID":invalid+=1
	if RotatingCompound.sweep(a,b,Vector2.ZERO,Vector2.ZERO,Vector2.ZERO,0.0,INF,0.2).status=="INVALID":invalid+=1
	return {"cases":7,"passed":passed,"invalid":invalid}

func triangle_shift(t:PackedVector3Array,delta:Vector3)->PackedVector3Array:
	var out:=PackedVector3Array()
	for point in t:out.append(point+delta)
	return out

func triangle_cases()->Dictionary:
	var a:=PackedVector3Array([Vector3.ZERO,Vector3(2,0,0),Vector3(0,0,2)])
	var crossing:=PackedVector3Array([Vector3(0.5,-1,0.5),Vector3(0.5,1,0.5),Vector3(0.5,0,1)])
	var cases:Array=[
		[triangle_shift(a,Vector3(3,0,0)),Vector3.ZERO,0.0,"SEPARATED",0.0],
		[triangle_shift(a,Vector3(0.5,0,0.5)),Vector3.ZERO,0.0,"CONTACT_CANDIDATE",0.0],
		[triangle_shift(a,Vector3(2,0,0)),Vector3.ZERO,0.0,"CONTACT_CANDIDATE",0.0],
		[triangle_shift(a,Vector3(0,1,0)),Vector3.ZERO,0.0,"SEPARATED",0.0],
		[triangle_shift(a,Vector3(0,2,0)),Vector3(0,-10,0),0.8,"CONTACT_CANDIDATE",0.2],
		[triangle_shift(a,Vector3(3,0,0)),Vector3(-10,0,0),0.8,"CONTACT_CANDIDATE",0.1],
		[crossing,Vector3.ZERO,0.0,"CONTACT_CANDIDATE",0.0],
		[triangle_shift(a,Vector3(0,2,0)),Vector3(0,10,0),0.8,"SEPARATED",0.0],
		[triangle_shift(a,Vector3(0,0.00000005,0)),Vector3.ZERO,0.0,"UNRESOLVED",0.0]
	]
	var passed:int=0;var error:float=0.0
	for c in cases:
		var before:PackedByteArray=var_to_bytes([a,c[0]])
		var h:Dictionary=TriangleSweep.sweep(a,c[0],c[1],c[2])
		var reverse:Dictionary=TriangleSweep.sweep(c[0],a,-Vector3(c[1]),c[2])
		if h.status!=c[3] or reverse.status!=c[3] or before!=var_to_bytes([a,c[0]]):continue
		if h.status=="CONTACT_CANDIDATE":
			var e:float=maxf(absf(float(h.time_s)-float(c[4])),absf(float(reverse.time_s)-float(c[4])))
			error=maxf(error,e)
			if e>=0.0000001 or float(h.lower_s)>float(h.time_s):continue
		passed+=1
	var invalid:int=0
	if TriangleSweep.sweep(a,PackedVector3Array([Vector3.ZERO,Vector3.RIGHT,Vector3.RIGHT*2.0]),Vector3.ZERO,0.2).status=="DEGENERATE_OR_INVALID":invalid+=1
	if TriangleSweep.sweep(a,PackedVector3Array(),Vector3.ZERO,0.2).status=="DEGENERATE_OR_INVALID":invalid+=1
	if TriangleSweep.sweep(a,a,Vector3.ZERO,-0.2).status=="INVALID":invalid+=1
	return {"cases":cases.size(),"passed":passed,"invalid":invalid,"max_time_error":error}

# Real triangles of the prism's possible first components, in the
# exact counterfactual yaw/translation pose. No scene node is moved.
func component_triangles(model:Node3D,id:int,origin:Vector2,pivot:Vector2,angle:float,translation:Vector2)->Array:
	var parts:Array=[]
	collect_meshes(model.chassis,Transform3D.IDENTITY,parts)
	for spin in model.wheel_spins:collect_meshes(spin.get_parent(),Transform3D.IDENTITY,parts)
	if parts.size()!=98 or id<0 or id>=parts.size():return []
	var part:Dictionary=parts[id]
	var mesh:Mesh=part.mesh
	var xf:Transform3D=model.transform*part.xf
	var faces:PackedVector3Array=mesh.get_faces()
	if faces.is_empty() or faces.size()%3!=0:return []
	var result:Array=[]
	for i in range(0,faces.size(),3):
		var t:=PackedVector3Array()
		var lo:=Vector3(INF,INF,INF);var hi:=Vector3(-INF,-INF,-INF)
		for j in range(3):
			var world:Vector3=xf*faces[i+j]
			var flat:Vector2=(Vector2(world.x,world.z)-origin-pivot).rotated(angle)+translation
			var point:=Vector3(flat.x,world.y,flat.y)
			if not point.is_finite():return []
			t.append(point);lo=lo.min(point);hi=hi.max(point)
		result.append({"tri":t,"lo":lo,"hi":hi})
	return result

# Full original mesh inventory, at the same hypothetical yaw pose as
# the prism oracle. Vertices are expressed around the respective pivots.
# All faces are kept; degenerate inputs must be reported, not removed.
func full_mesh_triangles(model:Node3D,origin:Vector2,pivot:Vector2,angle:float)->Dictionary:
	var parts:Array=[]
	collect_meshes(model.chassis,Transform3D.IDENTITY,parts)
	for spin in model.wheel_spins:collect_meshes(spin.get_parent(),Transform3D.IDENTITY,parts)
	var triangles:Array=[];var vertex_count:int=0;var degenerates:int=0;var counts:Array=[];var bad_ids:Dictionary={};var bad_components:Array=[]
	if parts.size()!=98:return {}
	for part in parts:
		var mesh:Mesh=part.mesh
		var xf:Transform3D=model.transform*part.xf
		for surface in range(mesh.get_surface_count()):
			var arrays:Array=mesh.surface_get_arrays(surface)
			if arrays.size()!=Mesh.ARRAY_MAX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:return {}
			vertex_count+=arrays[Mesh.ARRAY_VERTEX].size()
		var faces:PackedVector3Array=mesh.get_faces()
		if faces.is_empty() or faces.size()%3!=0:return {}
		counts.append(faces.size()/3)
		var component_bad:int=0
		var source_bad:int=0
		for i in range(0,faces.size(),3):
			var t:=PackedVector3Array()
			for j in range(3):
				var world:Vector3=xf*faces[i+j]
				var flat:Vector2=(Vector2(world.x,world.z)-origin-pivot).rotated(angle)
				var point:=Vector3(flat.x,world.y,flat.y)
				if not point.is_finite():return {}
				t.append(point)
			if AngularTriangle.prepare(t).is_empty():
				degenerates+=1;component_bad+=1;bad_ids[triangles.size()]=true
				if AngularTriangle.prepare(PackedVector3Array([faces[i],faces[i+1],faces[i+2]])).is_empty():source_bad+=1
			triangles.append(t)
		if component_bad>0:bad_components.append({"id":counts.size()-1,"mesh_class":mesh.get_class(),"pose_bad":component_bad,"source_bad":source_bad})
	return {"triangles":triangles,"parts":parts.size(),"vertices":vertex_count,"counts":counts,"degenerate":degenerates,"bad_ids":bad_ids,"bad_components":bad_components}

# Isolated full-mesh narrow-phase audit in a short interval STARTING
# at the first prism witness. This is not the earliest full-mesh TOI
# over the entire hypothetical approach, nor the real race trajectory.
# Export original vertices and motion, not rounded transformed Vector3.
func forensic_pair(ta:PackedVector3Array,tb:PackedVector3Array,o:Vector3,v:Vector3,wa:Vector3,wb:Vector3)->Dictionary:
	var a:Array=[];var b:Array=[]
	for p in ta:a.append(AngularTriangle.vec(p))
	for p in tb:b.append(AngularTriangle.vec(p))
	return {"a":a,"b":b,"offset":AngularTriangle.vec(o),"velocity":AngularTriangle.vec(v),"wa":AngularTriangle.vec(wa),"wb":AngularTriangle.vec(wb)}

# Audit-only binary64 export of the existing short-window geometry.
# Component ranges follow the original get_faces() order; no vertex welding.
func export_component_mesh(out:FileAccess,m:Dictionary,boxes:Array)->void:
	var data:=PackedFloat64Array([float(m.parts),float(m.triangles.size()),float(m.vertices),float(m.degenerate)])
	for n in m.counts:data.append(float(n))
	for tri in m.triangles:
		for p in tri:
			data.append(p.x);data.append(p.y);data.append(p.z)
	for box in boxes:
		for x in box:data.append(float(x))
	out.store_buffer(data.to_byte_array())

func export_component_window(aa:Dictionary,bb:Dictionary,o:Vector3,v:Vector3,wa:Vector3,wb:Vector3,horizon:float,pairs:Array)->bool:
	var dir:String=OS.get_environment("APEX_COMPONENT_EXPORT_DIR")
	if dir.is_empty():return true
	if native_component_index<1 or native_component_index>19:return false
	var weather:String="wet" if native_component_weather==1 else "dry"
	var path:String="%s/%s_%02d.bin" % [dir,weather,native_component_index]
	if FileAccess.file_exists(path):return false
	var pa:Dictionary=TriangleBVH.prepare_mesh(aa.triangles,true)
	var pb:Dictionary=TriangleBVH.prepare_mesh(bb.triangles,true)
	if pa.is_empty() or pb.is_empty():return false
	var zero:Array=[0.0,0.0,0.0]
	var ba:Array=TriangleBVH.swept_boxes(pa.points,zero,zero,zero,AngularTriangle.vec(wa),horizon)
	var bc:Array=TriangleBVH.swept_boxes(pb.points,AngularTriangle.vec(o),AngularTriangle.vec(v),zero,AngularTriangle.vec(wb),horizon)
	if ba.size()!=aa.triangles.size() or bc.size()!=bb.triangles.size():return false
	var out:=FileAccess.open(path,FileAccess.WRITE)
	if out==null:return false
	for x in [3065102,native_component_weather,native_component_index,horizon]:out.store_double(float(x))
	for p in [o,v,Vector3.ZERO,wa,wb]:
		out.store_double(p.x);out.store_double(p.y);out.store_double(p.z)
	export_component_mesh(out,aa,ba);export_component_mesh(out,bb,bc)
	out.store_double(pairs.size())
	for pair in pairs:
		out.store_double(pair.x);out.store_double(pair.y)
	out.flush()
	var ok:bool=out.get_error()==OK
	out.close()
	if ok:print("HYPER30651_COMPONENT_EXPORT "+JSON.stringify({"weather":weather,"index":native_component_index,"parts":int(aa.parts)+int(bb.parts),"triangles":aa.triangles.size()+bb.triangles.size(),"degenerate":int(aa.degenerate)+int(bb.degenerate),"candidates":pairs.size()}))
	return ok

func full_mesh_window_audit(a:Node3D,b:Node3D,origin:Vector2,ac:Vector2,bc:Vector2,prism:Dictionary)->Dictionary:
	var report:Dictionary={"valid":false,"status":"INVALID","parts":0,"vertices":0,"triangles":0,"degenerate":0,"degenerate_pairs":0,"degenerate_culled":0,"degenerate_candidates":0,"degenerate_separated":0,"degenerate_unresolved":0,"pairs":0,"culled":0,"candidates":0,"separated":0,"witnesses":0,"unresolved":0,"native_initial":0,"native_contradictions":0,"nodes":0,"build_us":0,"query_us":0,"narrow_us":0,"box_us":0,"tree_us":0,"reused":0,"matched":0,"reference_tree_us":0,"reference_query_us":0,"window_s":0.0,"max_pair_bracket_s":0.0,"legacy_unresolved":0,"refined_separated":0,"refinement_nodes":0,"uncertain_pairs":[]}
	if not bool(prism.get("valid",false)) or prism.get("first_hits",[]).is_empty():return report
	var time:float=INF
	for pair in prism.first_hits:time=minf(time,float(pair.upper_s))
	if not is_finite(time) or time<0.0 or time>0.2:return report
	var offset:Vector2=bc-ac
	var velocity:Vector2=-offset/0.2
	var start_offset:Vector2=offset+velocity*time
	var aa:Dictionary=full_mesh_triangles(a,origin,ac,0.4*time)
	var bb:Dictionary=full_mesh_triangles(b,origin,bc,-0.6*time)
	if aa.is_empty() or bb.is_empty():return report
	report.parts=int(aa.parts)+int(bb.parts)
	report.vertices=int(aa.vertices)+int(bb.vertices)
	report.triangles=aa.triangles.size()+bb.triangles.size()
	report.degenerate=int(aa.degenerate)+int(bb.degenerate)
	report.pairs=aa.triangles.size()*bb.triangles.size()
	report.degenerate_pairs=int(aa.degenerate)*bb.triangles.size()+int(bb.degenerate)*aa.triangles.size()-int(aa.degenerate)*int(bb.degenerate)
	report.bad_components_a=aa.bad_components;report.bad_components_b=bb.bad_components
	if report.parts!=196 or report.vertices!=37976 or aa.counts!=bb.counts or aa.triangles.size()!=28928 or bb.triangles.size()!=28928:
		report.status="INVENTORY_OR_DEGENERACY_FAILURE";return report
	var o:=Vector3(start_offset.x,0,start_offset.y)
	var v:=Vector3(velocity.x,0,velocity.y)
	var wa:=Vector3(0,-0.4,0);var wb:=Vector3(0,0.6,0)
	var horizon:float=minf(0.0001,0.2-time)
	report.window_s=horizon
	var before:PackedByteArray=var_to_bytes([aa.triangles,bb.triangles])
	var h:Dictionary=TriangleBVH.candidates(aa.triangles,bb.triangles,o,v,Vector3.ZERO,wa,wb,horizon,4,100000,true,full_mesh_topologies,true)
	report.status=h.status
	if h.status!="COMPLETE":return report
	if not export_component_window(aa,bb,o,v,wa,wb,horizon,h.pairs):
		report.status="COMPONENT_EXPORT_FAILURE";return report
	report.culled=h.culled;report.candidates=h.pairs.size()
	report.nodes=h.node_visits;report.build_us=h.build_us;report.query_us=h.query_us
	for key in ["box_us","tree_us","reference_tree_us","reference_query_us"]:report[key]=int(h[key])
	report.reused=int(h.reused);report.matched=int(h.matched)
	if full_mesh_topologies.is_empty():full_mesh_topologies=h.topologies
	elif not h.matched:report.status="REFIT_MISMATCH";return report
	var start:int=Time.get_ticks_usec()
	var valid:bool=int(h.total)==int(report.pairs) and int(report.culled)+int(report.candidates)==int(report.pairs)
	for pair in h.pairs:
		var ta:PackedVector3Array=aa.triangles[pair.x]
		var tb:PackedVector3Array=bb.triangles[pair.y]
		var bad:bool=aa.bad_ids.has(pair.x) or bb.bad_ids.has(pair.y)
		var hit:Dictionary=AngularTriangle.sweep_degenerate(ta,tb,o,v,Vector3.ZERO,wa,wb,horizon) if bad else AngularTriangle.sweep(ta,tb,o,v,Vector3.ZERO,wa,wb,horizon)
		if bad:
			report.degenerate_candidates+=1
			if hit.status=="NO_CONTACT":report.degenerate_separated+=1
			elif hit.status=="UNRESOLVED":report.degenerate_unresolved+=1
			else:valid=false
		match hit.status:
			"NO_CONTACT":report.separated+=1
			"CONTACT_BRACKET":
				report.witnesses+=1
				if not report.has("seed_pair"):report["seed_pair"]=[pair.x,pair.y]
				var lo:float=hit.lower_s;var hi:float=hit.upper_s
				report.max_pair_bracket_s=maxf(float(report.max_pair_bracket_s),hi-lo)
				valid=valid and lo>=0.0 and hi>=lo and hi<=horizon and hi-lo<0.000002
			"UNRESOLVED":
				report.legacy_unresolved+=1
				var refinement:Dictionary=AngularTriangle.refine_unresolved(hit,ta,tb,o,v,Vector3.ZERO,wa,wb,horizon)
				var applied:bool=not bad and refinement.status=="NO_CONTACT"
				report.refinement_nodes+=int(refinement.get("nodes",0)) if refinement.status=="NO_CONTACT" else int(refinement.get("refinement_nodes",0))
				report.uncertain_pairs.append({"pair":[pair.x,pair.y],"lower_s":hit.lower_s,"upper_s":hit.upper_s,"nodes":hit.nodes,"motion":forensic_pair(ta,tb,o,v,wa,wb),"refinement":refinement,"applied":applied})
				if applied:
					report.separated+=1;report.refined_separated+=1
					hit=refinement
				else:report.unresolved+=1
			_:valid=false
		var shifted:=PackedVector3Array()
		for p in tb:shifted.append(p+o)
		if native_triangle_witness(ta,shifted):
			report.native_initial+=1
			if hit.status=="NO_CONTACT":report.native_contradictions+=1;valid=false
	report.narrow_us=Time.get_ticks_usec()-start
	report.degenerate_culled=int(report.degenerate_pairs)-int(report.degenerate_candidates)
	valid=valid and int(report.degenerate_culled)>=0 and int(report.degenerate_culled)<=int(report.culled) and int(report.degenerate_candidates)==int(report.degenerate_separated)+int(report.degenerate_unresolved) and int(report.degenerate_unresolved)==0
	report.valid=valid and int(report.legacy_unresolved)==int(report.unresolved)+int(report.refined_separated) and int(report.candidates)==int(report.separated)+int(report.witnesses)+int(report.unresolved) and before==var_to_bytes([aa.triangles,bb.triangles])
	return report

# Full 200ms search on every original-mesh event (dry and wet).
# Same counterfactual translation and yaw; not the live race motion.
# Export the same original 200ms counterfactual geometry and the existing
# flat ID partition. Bounds are NOT exported or trusted by the native solver.
func flatten_temporal_topology(node:Dictionary,rows:Array)->int:
	var index:int=rows.size()
	rows.append([])
	var left:int=0;var right:int=0
	if not node.has("ids"):
		left=flatten_temporal_topology(node.left,rows)+1
		right=flatten_temporal_topology(node.right,rows)+1
	rows[index]=[node.count,left,right,node.get("ids",[])]
	return index

func write_temporal_topology(out:FileAccess,node:Dictionary)->void:
	var rows:Array=[]
	flatten_temporal_topology(node,rows)
	var data:=PackedFloat64Array([float(rows.size())])
	for row in rows:
		for x in [row[0],row[1],row[2],row[3].size()]:data.append(float(x))
		for id in row[3]:data.append(float(id))
	out.store_buffer(data.to_byte_array())

func write_temporal_mesh(out:FileAccess,triangles:Array)->void:
	var data:=PackedFloat64Array([float(triangles.size())])
	for tri in triangles:
		for p in tri:
			data.append(p.x);data.append(p.y);data.append(p.z)
	out.store_buffer(data.to_byte_array())

func export_temporal_window(aa:Dictionary,bb:Dictionary,o:Vector3,v:Vector3,wa:Vector3,wb:Vector3,seed:Array)->bool:
	var dir:String=OS.get_environment("APEX_TEMPORAL_EXPORT_DIR")
	if dir.is_empty():return true
	if full_mesh_topologies.size()!=2 or native_component_index<1 or native_component_index>19 or (not seed.is_empty() and seed.size()!=2):return false
	var weather:String="wet" if native_component_weather==1 else "dry"
	var path:String="%s/%s_%02d.bin" % [dir,weather,native_component_index]
	if FileAccess.file_exists(path):return false
	var out:=FileAccess.open(path,FileAccess.WRITE)
	if out==null:return false
	for x in [3065103,native_component_weather,native_component_index,0.2]:out.store_double(float(x))
	for p in [o,v,Vector3.ZERO,wa,wb]:
		out.store_double(p.x);out.store_double(p.y);out.store_double(p.z)
	out.store_double(0.0 if seed.is_empty() else float(seed[0]+1))
	out.store_double(0.0 if seed.is_empty() else float(seed[1]+1))
	write_temporal_mesh(out,aa.triangles);write_temporal_mesh(out,bb.triangles)
	write_temporal_topology(out,full_mesh_topologies[0]);write_temporal_topology(out,full_mesh_topologies[1])
	out.flush()
	var ok:bool=out.get_error()==OK
	out.close()
	if not ok:return false
	if aa.counts.size()!=98 or bb.counts.size()!=98:return false
	var groups:=FileAccess.open(path+".groups",FileAccess.WRITE)
	if groups==null:return false
	for x in [3065104,native_component_weather,native_component_index]:groups.store_double(float(x))
	for counts in [aa.counts,bb.counts]:
		groups.store_double(counts.size())
		for n in counts:groups.store_double(float(n))
	groups.flush()
	ok=groups.get_error()==OK
	groups.close()
	if ok:print("HYPER30651_TEMPORAL_EXPORT "+JSON.stringify({"weather":weather,"index":native_component_index,"triangles":aa.triangles.size()+bb.triangles.size()}))
	return ok

func full_interval_probe(a:Node3D,b:Node3D,prism:Dictionary,seed_pair:Array)->Dictionary:
	var ha:Dictionary=vertex_hull(a);var hb:Dictionary=vertex_hull(b)
	if ha.is_empty() or hb.is_empty() or not bool(prism.get("valid",false)):return {"valid":false,"status":"INVALID_INVENTORY"}
	var origin:Vector2=ha.hull[0];var ac:=Vector2.ZERO;var bc:=Vector2.ZERO
	for p in ha.hull:ac+=p-origin
	for p in hb.hull:bc+=p-origin
	ac/=float(ha.hull.size());bc/=float(hb.hull.size())
	var aa:Dictionary=full_mesh_triangles(a,origin,ac,0.0)
	var bb:Dictionary=full_mesh_triangles(b,origin,bc,0.0)
	if aa.is_empty() or bb.is_empty() or aa.triangles.size()!=28928 or bb.triangles.size()!=28928 or int(aa.vertices)+int(bb.vertices)!=37976:return {"valid":false,"status":"INVALID_INVENTORY"}
	var offset:Vector2=bc-ac;var velocity:Vector2=-offset/0.2
	var o:=Vector3(offset.x,0,offset.y);var v:=Vector3(velocity.x,0,velocity.y)
	var wa:=Vector3(0,-0.4,0);var wb:=Vector3(0,0.6,0)
	if not export_temporal_window(aa,bb,o,v,wa,wb,seed_pair):return {"valid":false,"status":"TEMPORAL_EXPORT_FAILURE"}
	var before:PackedByteArray=var_to_bytes([aa.triangles,bb.triangles])
	# Paired comparison on identical input, same runner, same topology.
	# Alternate order to reduce systematic warm-cache timing bias.
	var results:Array=[{}, {}, {}, {}, {}, {}]
	# Rotate six modes; the sixth generates SAT axes on demand.
	for k in range(6):
		var mode:int=(k+full_mesh_perf_index)%6
		results[mode]=TriangleBVH.first_contact(aa.triangles,bb.triangles,o,v,Vector3.ZERO,wa,wb,0.2,4,100000,true,full_mesh_topologies,seed_pair,true,mode>0,mode>=2,mode>=3,mode>=4,mode==5)
	full_mesh_perf_index+=1
	var reference:Dictionary=results[0];var cached:Dictionary=results[1];var angular:Dictionary=results[2];var static_reference:Dictionary=results[3];var cutoff_reference:Dictionary=results[4];var h:Dictionary=results[5]
	var baseline:Dictionary=reference.duplicate(true);var intermediate:Dictionary=cached.duplicate(true);var angular_reference:Dictionary=angular.duplicate(true);var static_baseline:Dictionary=static_reference.duplicate(true);var cutoff_baseline:Dictionary=cutoff_reference.duplicate(true);var candidate:Dictionary=h.duplicate(true)
	for key in ["build_us","query_us","bound_optimized","radius_computations","radius_cache_hits","static_optimized","prepare_us","static_us","tree_us"]:
		baseline.erase(key);intermediate.erase(key);angular_reference.erase(key);static_baseline.erase(key);cutoff_baseline.erase(key);candidate.erase(key)
	h["perf_matched"]=baseline==intermediate and intermediate==angular_reference and angular_reference==static_baseline and static_baseline==cutoff_baseline and cutoff_baseline==candidate
	h["angular_matched"]=intermediate==angular_reference
	h["static_matched"]=angular_reference==static_baseline
	h["cutoff_matched"]=static_baseline==cutoff_baseline
	h["lazy_matched"]=cutoff_baseline==candidate
	h["lazy_reference_build_us"]=cutoff_reference.get("build_us",0);h["lazy_reference_query_us"]=cutoff_reference.get("query_us",0)
	h["static_reference_build_us"]=static_reference.get("build_us",0);h["static_reference_query_us"]=static_reference.get("query_us",0)
	h["static_reference_static_us"]=static_reference.get("static_us",0)
	h["angular_build_us"]=angular.get("build_us",0);h["angular_query_us"]=angular.get("query_us",0)
	h["angular_static_us"]=angular.get("static_us",0)
	h["reference_build_us"]=reference.get("build_us",0);h["reference_query_us"]=reference.get("query_us",0)
	h["cached_build_us"]=cached.get("build_us",0);h["cached_query_us"]=cached.get("query_us",0)
	h["valid"]=false;h["horizon_s"]=0.2
	if h.status!="CONTACT_BRACKET":return h
	var lo:float=h.lower_s;var hi:float=h.upper_s
	var pair:Array=h.witness_pair
	var ta:PackedVector3Array=aa.triangles[pair[0]];var tb:PackedVector3Array=bb.triangles[pair[1]]
	var witness:float=AngularTriangle.sample(AngularTriangle.prepare(ta),AngularTriangle.prepare(tb),AngularTriangle.vec(o),AngularTriangle.vec(v),[0.0,0.0,0.0],AngularTriangle.vec(wa),AngularTriangle.vec(wb),hi)
	h["witness_gap"]=witness
	h["witness_motion"]=forensic_pair(ta,tb,o,v,wa,wb)
	for u in h.uncertain_pairs:
		u["motion"]=forensic_pair(aa.triangles[u.pair[0]],bb.triangles[u.pair[1]],o,v,wa,wb)
	var native_a:=PackedVector3Array();var native_b:=PackedVector3Array()
	var basis_a:=Basis(Vector3.DOWN,0.4*hi);var basis_b:=Basis(Vector3.UP,0.6*hi)
	for p in ta:native_a.append(basis_a*p)
	for p in tb:native_b.append(basis_b*p+o+v*hi)
	h["native_witness"]=native_triangle_witness(native_a,native_b)
	var prism_lower:float=INF
	for p in prism.first_hits:prism_lower=minf(prism_lower,float(p.lower_s))
	h["prism_lower_s"]=prism_lower
	h.valid=bool(h.perf_matched) and bool(h.angular_matched) and bool(h.static_matched) and bool(h.cutoff_matched) and bool(h.lazy_matched) and bool(h.static_optimized) and bool(h.bound_optimized) and int(h.radius_computations)>0 and int(h.radius_cache_hits)>0 and int(h.total)==836829184 and int(h.tested)+int(h.excluded)==int(h.total) and lo>=0.0 and hi>=lo and hi<=0.2 and hi-lo<0.000002 and hi>=prism_lower-0.000002 and int(h.tested)+int(h.seed_checks)<=100000 and int(h.separated)+int(h.unresolved)+int(h.witnesses)==int(h.tested) and is_finite(witness) and witness<=0.0 and before==var_to_bytes([aa.triangles,bb.triangles])
	return h

func triangle_aabb_separated(a:Dictionary,b:Dictionary)->bool:
	var lo:Vector3=a.lo;var hi:Vector3=a.hi
	var bl:Vector3=b.lo;var bh:Vector3=b.hi
	for i in range(3):
		if float(bl[i])-float(hi[i])>TriangleSweep.EPS or float(lo[i])-float(bh[i])>TriangleSweep.EPS:return true
	return false

# Independent Godot segment-triangle witness. Coplanar and tangent
# cases can be missed by this oracle, so absence is not a certificate.
func native_triangle_witness(a:PackedVector3Array,b:PackedVector3Array)->bool:
	for i in range(3):
		if Geometry3D.segment_intersects_triangle(a[i],a[(i+1)%3],b[0],b[1],b[2])!=null:return true
		if Geometry3D.segment_intersects_triangle(b[i],b[(i+1)%3],a[0],a[1],a[2])!=null:return true
	return false

func triangle_prism_audit(a:Node3D,b:Node3D,origin:Vector2,ac:Vector2,bc:Vector2,prism:Dictionary)->Dictionary:
	var report:Dictionary={"valid":true,"component_pairs":0,"triangle_pairs":0,"culled":0,"tested":0,"separated":0,"candidate":0,"uncertain":0,"degenerate":0,"native_hits":0,"surface_separated_pairs":0,"surface_candidate_pairs":0,"surface_uncertain_pairs":0}
	var offset:Vector2=bc-ac
	var velocity:Vector2=-offset/0.2
	if not bool(prism.get("valid",false)) or prism.get("first_hits",[]).is_empty():report.valid=false;return report
	for pair in prism.first_hits:
		var t:float=pair.upper_s
		var aa:Array=component_triangles(a,int(pair.a_id),origin,ac,0.4*t,Vector2.ZERO)
		var bb:Array=component_triangles(b,int(pair.b_id),origin,bc,-0.6*t,offset+velocity*t)
		if aa.is_empty() or bb.is_empty():report.valid=false;continue
		report.component_pairs+=1
		var contact:bool=false;var uncertain:bool=false
		for ta in aa:
			for tb in bb:
				report.triangle_pairs+=1
				if triangle_aabb_separated(ta,tb):
					report.culled+=1;continue
				report.tested+=1
				var h:Dictionary=TriangleSweep.sweep(ta.tri,tb.tri,Vector3.ZERO,0.0)
				var reverse:Dictionary=TriangleSweep.sweep(tb.tri,ta.tri,Vector3.ZERO,0.0)
				if h.status!=reverse.status:report.valid=false
				var native:bool=native_triangle_witness(ta.tri,tb.tri)
				if native:
					report.native_hits+=1
					if h.status=="SEPARATED":report.valid=false
				match h.status:
					"SEPARATED":report.separated+=1
					"CONTACT_CANDIDATE":report.candidate+=1;contact=true
					"UNRESOLVED":report.uncertain+=1;uncertain=true
					"DEGENERATE_OR_INVALID":report.degenerate+=1;uncertain=true
					_:report.valid=false
		if contact:report.surface_candidate_pairs+=1
		elif uncertain:report.surface_uncertain_pairs+=1
		else:report.surface_separated_pairs+=1
	report.valid=bool(report.valid) and int(report.component_pairs)==prism.first_hits.size() and int(report.triangle_pairs)>0 and int(report.triangle_pairs)==int(report.culled)+int(report.tested) and int(report.tested)==int(report.separated)+int(report.candidate)+int(report.uncertain)+int(report.degenerate)
	return report

func prism_cases()->Dictionary:
	var square:PackedVector2Array=square_at(Vector2.ZERO)
	var a:Array=[{"id":1,"poly":square,"min_y":0.0,"max_y":1.0}]
	var b:Array=[{"id":2,"poly":square,"min_y":2.0,"max_y":3.0}]
	var passed:int=0
	var h:Dictionary=RotatingCompound.sweep(a,b,Vector2(4,0),Vector2(-10,0),Vector2.ZERO,0.0,0.0,0.8,true)
	if h.status=="NO_CONTACT" and int(h.vertical_culled)==1:passed+=1
	if RotatingCompound.sweep(a,b,Vector2(4,0),Vector2(-10,0),Vector2.ZERO,0.0,0.0,0.8).status=="CONTACT_BRACKET":passed+=1
	b[0].min_y=0.5
	h=RotatingCompound.sweep(a,b,Vector2(4,0),Vector2(-10,0),Vector2.ZERO,0.0,0.0,0.8,true)
	if h.status=="CONTACT_BRACKET" and float(h.lower_s)<=0.200000001 and float(h.upper_s)>=0.199999999 and h.hits.size()==1 and float(h.hits[0].vertical_gap)<0.0:passed+=1
	b[0].min_y=1.0
	h=RotatingCompound.sweep(a,b,Vector2.ZERO,Vector2.ZERO,Vector2.ZERO,0.0,0.0,0.0,true)
	if h.status=="CONTACT_BRACKET" and float(h.upper_s)==0.0 and float(h.hits[0].vertical_gap)==0.0:passed+=1
	b[0].min_y=0.5
	if RotatingCompound.sweep(a,b,Vector2.ZERO,Vector2.ZERO,Vector2.ZERO,0.0,0.0,0.0,true).status=="INITIAL_OVERLAP":passed+=1
	b[0].min_y=1.000000005
	if RotatingCompound.sweep(a,b,Vector2.ZERO,Vector2.ZERO,Vector2.ZERO,0.0,0.0,0.0,true).status=="UNRESOLVED":passed+=1
	# A nearer elevated component must not mask the lower component.
	b=[{"id":2,"poly":square_at(Vector2(-1,0)),"min_y":2.0,"max_y":3.0},{"id":3,"poly":square,"min_y":0.0,"max_y":1.0}]
	h=RotatingCompound.sweep(a,b,Vector2(4,0),Vector2(-10,0),Vector2.ZERO,0.0,0.0,0.8,true)
	if h.status=="CONTACT_BRACKET" and float(h.lower_s)<=0.200000001 and float(h.upper_s)>=0.199999999 and int(h.vertical_culled)==1 and h.hits.size()==1 and int(h.hits[0].b_id)==3:passed+=1
	var invalid:int=0
	for bad in [{"id":2,"poly":square},{"id":2,"poly":square,"min_y":2.0,"max_y":1.0},{"id":2,"poly":square,"min_y":0.0,"max_y":INF}]:
		if RotatingCompound.sweep(a,[bad],Vector2.ZERO,Vector2.ZERO,Vector2.ZERO,0.0,0.0,0.0,true).status=="INVALID":invalid+=1
	return {"cases":7,"passed":passed,"invalid":invalid}

func prism_counterfactual(pa:Array,pb:Array,offset:Vector2,v:Vector2,wa:float,wb:float,planar:Dictionary)->Dictionary:
	var before:PackedByteArray=var_to_bytes([pa,pb])
	var h:Dictionary=RotatingCompound.sweep(pa,pb,offset,v,Vector2.ZERO,wa,wb,0.2,true)
	var lifted:Array=pb.duplicate(true)
	for part in lifted:
		part.min_y=float(part.min_y)+10.0;part.max_y=float(part.max_y)+10.0
	var no_contact:Dictionary=RotatingCompound.sweep(pa,lifted,offset,v,Vector2.ZERO,wa,wb,0.2,true)
	var lifted_ok:bool=no_contact.status=="NO_CONTACT" and int(no_contact.vertical_culled)==9604 and int(no_contact.checked)==0
	if h.status!="CONTACT_BRACKET":return {"valid":false,"status":h.status,"lifted":lifted_ok}
	var width:float=float(h.upper_s)-float(h.lower_s)
	var lo:float=maxf(0.0,float(h.lower_s)-0.000002);var hi:float=minf(0.2,float(h.upper_s)+0.000002)
	if static_component_union(pa,pb,offset,v,wa,wb,lo,true) or not static_component_union(pa,pb,offset,v,wa,wb,hi,true):return {"valid":false,"status":"ORACLE_WITNESS_FAILED"}
	for i in range(14):
		var mid:float=(lo+hi)*0.5
		if static_component_union(pa,pb,offset,v,wa,wb,mid,true):hi=mid
		else:lo=mid
	var error:float=maxf(0.0,maxf(float(h.lower_s)-hi,hi-float(h.upper_s)))
	var excluded:int=0
	for pair in planar.hits:
		var ya:Dictionary=pa[int(pair.a_id)];var yb:Dictionary=pb[int(pair.b_id)]
		if float(ya.max_y)<float(yb.min_y) or float(yb.max_y)<float(ya.min_y):excluded+=1
	var valid:bool=lifted_ok and width>=0.0 and width<0.000002 and error<0.000002 and float(h.upper_s)>=float(planar.lower_s)-0.000002 and int(h.checked)+int(h.culled)==9604 and int(h.vertical_culled)>0 and before==var_to_bytes([pa,pb])
	return {"valid":valid,"lifted":lifted_ok,"width_s":width,"error_s":error,"vertical_culled":h.vertical_culled,"excluded_planar_first":excluded,"delay_s":float(h.upper_s)-float(planar.upper_s),"checked":h.checked,"culled":h.culled,"first_hits":h.hits}

func rotating_component_counterfactual(a:Array,b:Array,ac:Vector2,bc:Vector2)->Dictionary:
	var pa:Array=local_components(a,ac);var pb:Array=local_components(b,bc)
	var offset:Vector2=bc-ac
	var v:Vector2=-offset/0.2
	var wa:float=0.4;var wb:float=-0.6
	var before:PackedByteArray=var_to_bytes([pa,pb])
	var h:Dictionary=RotatingCompound.sweep(pa,pb,offset,v,Vector2.ZERO,wa,wb,0.2)
	if h.status!="CONTACT_BRACKET":return {"valid":false,"status":h.status}
	var width:float=float(h.upper_s)-float(h.lower_s)
	# Independent union witness on both sides of the computed bracket,
	# and bisection of that witnessed transition. This cross-check is
	# not a replacement for the conservative continuous certificate.
	var lo:float=maxf(0.0,float(h.lower_s)-0.000002)
	var hi:float=minf(0.2,float(h.upper_s)+0.000002)
	var separated:bool=not static_component_union(pa,pb,offset,v,wa,wb,lo)
	var contact:bool=static_component_union(pa,pb,offset,v,wa,wb,hi)
	if not separated or not contact:return {"valid":false,"status":"ORACLE_WITNESS_FAILED"}
	for i in range(14):
		var mid:float=(lo+hi)*0.5
		if static_component_union(pa,pb,offset,v,wa,wb,mid):hi=mid
		else:lo=mid
	var error:float=maxf(0.0,maxf(float(h.lower_s)-hi,hi-float(h.upper_s)))
	var valid:bool=width>=0.0 and width<0.000002 and error<0.000002 and not h.hits.is_empty() and int(h.checked)+int(h.culled)==9604 and before==var_to_bytes([pa,pb])
	var prism:Dictionary=prism_counterfactual(pa,pb,offset,v,wa,wb,h)
	return {"valid":valid,"width_s":width,"error_s":error,"checked":h.checked,"culled":h.culled,"nodes":h.nodes,"possible_first_pairs":h.hits.size(),"prism":prism}

func compound_counterfactual(a:Node3D,b:Node3D,ha:PackedVector2Array,hb:PackedVector2Array)->Dictionary:
	var origin:Vector2=ha[0]
	var ca:Dictionary=component_hulls(a,origin);var cb:Dictionary=component_hulls(b,origin)
	if ca.is_empty() or cb.is_empty():return {}
	var ac:=Vector2.ZERO;var bc:=Vector2.ZERO
	for p in ha:ac+=p-origin
	for p in hb:bc+=p-origin
	ac/=float(ha.size());bc/=float(hb.size())
	var v:Vector2=(ac-bc)/0.2
	var before:PackedByteArray=var_to_bytes([ca.parts,cb.parts])
	var h:Dictionary=Compound.sweep(ca.parts,cb.parts,v,Vector2.ZERO,0.2)
	var stationary:Dictionary=Compound.sweep(ca.parts,cb.parts,Vector2.ZERO,Vector2.ZERO,0.2)
	var oracle:float=compound_oracle(ca.parts,cb.parts,v,0.2)
	var hit:bool=h.status=="CONTACT"
	var error:float=absf(float(h.get("time_s",0.0))-oracle) if is_finite(oracle) else 0.0
	var total:int=int(h.get("checked",0))+int(h.get("culled",0))
	var valid:bool=stationary.status=="NO_CONTACT" and h.status in ["CONTACT","NO_CONTACT"] and hit==is_finite(oracle) and error<0.000002 and total==9604 and before==var_to_bytes([ca.parts,cb.parts])
	if hit:valid=valid and not h.hits.is_empty()
	var rotating:Dictionary=rotating_component_counterfactual(ca.parts,cb.parts,ac,bc)
	var triangle:Dictionary=triangle_prism_audit(a,b,origin,ac,bc,rotating.get("prism",{}))
	var full_mesh:Dictionary=full_mesh_window_audit(a,b,origin,ac,bc,rotating.get("prism",{}))
	return {"full_mesh":full_mesh,"triangle":triangle,"valid":valid,"hit":hit,"error_s":error,"checked":int(h.get("checked",0)),"culled":int(h.get("culled",0)),"vertices":int(ca.vertices)+int(cb.vertices),"rotating":rotating}

# Independent float-vector SAT oracle for rotated samples. The
# interval certificate, not this discrete search, excludes earlier
# impacts. The oracle supplies a separate witnessed crossing.
func rotated_polygon(poly:PackedVector2Array,angle:float,offset:Vector2)->PackedVector2Array:
	var result:=PackedVector2Array()
	for p in poly:result.append(p.rotated(angle)+offset)
	return result

func rotating_oracle_gap(a:PackedVector2Array,b:PackedVector2Array,offset:Vector2,v:Vector2,wa:float,wb:float,t:float)->float:
	return polygon_gap(rotated_polygon(a,wa*t,Vector2.ZERO),rotated_polygon(b,wb*t,offset+v*t))

func rotation_cases()->Dictionary:
	var a:PackedVector2Array=square_at(Vector2.ZERO)
	var bar:=PackedVector2Array([Vector2(-2,-0.25),Vector2(2,-0.25),Vector2(2,0.25),Vector2(-2,0.25)])
	var passed:int=0;var max_width:float=0.0
	# Exact translation reference, constant acceleration reference,
	# rotating bar against a square, initial overlap, far separation,
	# symmetry and zero horizon.
	for c in [[Vector2(4,0),Vector2(-10,0),Vector2.ZERO,0.2,0.2],[Vector2(4,0),Vector2.ZERO,Vector2(-16,0),1.0,0.5]]:
		var h:Dictionary=Rotating.sweep(a,a,c[0],c[1],c[2],0.0,0.0,c[3])
		if h.status=="CONTACT_BRACKET" and float(h.lower_s)<=float(c[4])+0.000000001 and float(h.upper_s)>=float(c[4])-0.000000001 and float(h.upper_s)-float(h.lower_s)<0.000002:
			passed+=1;max_width=maxf(max_width,float(h.upper_s)-float(h.lower_s))
	# The horizontal bar starts entirely above the square and rotates
	# into it. Its lower tip is a vertex at angle theta; solve
	# 2*sin(theta)+.25*cos(theta)=1.5. At this angle the vertex's
	# horizontal coordinate is outside x=1, so use a wider target.
	var wide:=PackedVector2Array([Vector2(-3,-1),Vector2(3,-1),Vector2(3,1),Vector2(-3,1)])
	var angle:float=asin(1.5/sqrt(4.0625))-atan2(0.25,2.0)
	var expected:float=angle/2.0
	var h:Dictionary=Rotating.sweep(wide,bar,Vector2(0,2.5),Vector2.ZERO,Vector2.ZERO,0.0,2.0,1.0)
	if h.status=="CONTACT_BRACKET" and float(h.lower_s)<=expected and float(h.upper_s)>=expected and float(h.upper_s)-float(h.lower_s)<0.000002:
		passed+=1;max_width=maxf(max_width,float(h.upper_s)-float(h.lower_s))
	var reverse:Dictionary=Rotating.sweep(bar,wide,Vector2(0,-2.5),Vector2.ZERO,Vector2.ZERO,2.0,0.0,1.0)
	if reverse.status=="CONTACT_BRACKET" and float(reverse.lower_s)<=expected and float(reverse.upper_s)>=expected and float(reverse.upper_s)-float(reverse.lower_s)<0.000002:passed+=1
	if Rotating.sweep(a,bar,Vector2(20,0),Vector2.ZERO,Vector2.ZERO,3.0,-4.0,1.0).status=="NO_CONTACT":passed+=1
	if Rotating.sweep(a,a,Vector2(0.5,0),Vector2.ZERO,Vector2.ZERO,0.0,1.0,0.2).status=="INITIAL_OVERLAP":passed+=1
	if Rotating.sweep(a,a,Vector2(4,0),Vector2.ZERO,Vector2.ZERO,0.0,1.0,0.0).status=="NO_CONTACT":passed+=1
	# A tiny positive stationary gap below the numerical guard is
	# unresolved, not a false contact or a certified separation.
	var tiny:=PackedVector2Array([Vector2(0,0),Vector2(0.001,0),Vector2(0.001,0.001),Vector2(0,0.001)])
	var near:Dictionary=Rotating.sweep(tiny,tiny,Vector2(0.001000005,0),Vector2.ZERO,Vector2.ZERO,0.0,0.0,0.0)
	if near.status=="UNRESOLVED":passed+=1
	var invalid:int=0
	if Rotating.sweep([],a,Vector2.ZERO,Vector2.ZERO,Vector2.ZERO,0.0,0.0,0.2).status=="INVALID":invalid+=1
	if Rotating.sweep(a,a,Vector2.ZERO,Vector2.ZERO,Vector2.ZERO,0.0,INF,0.2).status=="INVALID":invalid+=1
	if Rotating.sweep(a,a,Vector2.ZERO,Vector2.ZERO,Vector2.ZERO,0.0,0.0,-1.0).status=="INVALID":invalid+=1
	return {"cases":8,"passed":passed,"invalid":invalid,"max_bracket_s":max_width}

func rotating_counterfactual(ha:PackedVector2Array,hb:PackedVector2Array)->Dictionary:
	# Keep the same measured hulls and use centroid pivots, not a
	# modification to any real race or rendered trajectory.
	var origin:Vector2=ha[0]
	var a:PackedVector2Array=shifted_polygon(ha,-origin)
	var b:PackedVector2Array=shifted_polygon(hb,-origin)
	var ca:=Vector2.ZERO;var cb:=Vector2.ZERO
	for p in a:ca+=p
	for p in b:cb+=p
	ca/=float(a.size());cb/=float(b.size())
	a=shifted_polygon(a,-ca);b=shifted_polygon(b,-cb)
	var offset:Vector2=cb-ca
	var v:Vector2=-offset/0.2
	var max_width:float=0.0;var max_error:float=0.0;var nodes:int=0
	var passed:int=0
	for rates in [[0.4,-0.6],[-0.6,0.4]]:
		var wa:float=rates[0];var wb:float=rates[1]
		var h:Dictionary=Rotating.sweep(a,b,offset,v,Vector2.ZERO,wa,wb,0.2)
		if h.status!="CONTACT_BRACKET":continue
		var lo:float=0.0;var hi:float=0.0;var found:bool=false
		for i in range(1,257):
			hi=0.2*float(i)/256.0
			if rotating_oracle_gap(a,b,offset,v,wa,wb,hi)<=0.0:
				found=true;break
			lo=hi
		if not found:continue
		for i in range(32):
			var mid:float=(lo+hi)*0.5
			if rotating_oracle_gap(a,b,offset,v,wa,wb,mid)>0.0:lo=mid
			else:hi=mid
		var width:float=float(h.upper_s)-float(h.lower_s)
		var error:float=maxf(0.0,maxf(float(h.lower_s)-hi,hi-float(h.upper_s)))
		if width>=0.0 and width<0.000002 and error<0.000002 and float(h.witness_gap)<=0.0:
			passed+=1;max_width=maxf(max_width,width);max_error=maxf(max_error,error);nodes+=int(h.nodes)
	return {"passed":passed,"max_bracket_s":max_width,"max_oracle_error_s":max_error,"nodes":nodes}

func hull_gap_report(a:Node3D,b:Node3D)->Dictionary:
	var ha:Dictionary=vertex_hull(a);var hb:Dictionary=vertex_hull(b)
	var ra:Dictionary=rigid_bound(a);var rb:Dictionary=rigid_bound(b)
	if ha.is_empty() or hb.is_empty() or ra.is_empty() or rb.is_empty():return {}
	if not hull_inside_rectangle(ha.hull,ra) or not hull_inside_rectangle(hb.hull,rb):return {}
	var hull_gap:float=polygon_gap(ha.hull,hb.hull)
	var box_gap:float=sat_gap(ra,rb)
	# Any strictly positive bound separation must also separate hulls.
	if not is_finite(hull_gap) or not is_finite(box_gap) or (box_gap>0.0006 and hull_gap<=0.0):return {}
	var sweep:Dictionary=rigid_counterfactual(ha.hull,hb.hull)
	var compound:Dictionary=compound_counterfactual(a,b,ha.hull,hb.hull)
	var rotation:Dictionary=rotating_counterfactual(ha.hull,hb.hull)
	return {"hull_gap":hull_gap,"box_gap":box_gap,"vertices":int(ha.vertices)+int(hb.vertices),"rigid_sweep":sweep,"compound":compound,"rotation":rotation}

# Test real rendered models at each committed impulse timestamp, not
# a coarse 50ms sample. Reuse the existing isolated preview renderer
# with a separate kernel; no event-induced displacement or mesh edit.
func exact_mesh_event_audit(ui,view,wet:bool)->Dictionary:
	var report:Dictionary={"valid":true,"ticks":0,"impulses":0,"rear":0,"side":0,"hull_separated":0,"hull_touching":0,"hull_overlap_inconclusive":0,"box_separated":0,"vertices":0,"max_hull_gap_world":0.0,"min_hull_gap_world":INF,"max_box_gap_world":0.0,"drs_checks":0,"seek_checks":0,"rigid_sweep_pass":0,"rigid_sweep_max_error_s":0.0,"rigid_sweep_min_time_s":0.2,"rigid_sweep_max_time_s":0.0,"compound_pass":0,"compound_hits":0,"compound_checked":0,"compound_culled":0,"compound_vertices":0,"compound_error_s":0.0,"rotation_pass":0,"rotation_width_s":0.0,"rotation_error_s":0.0,"rotation_nodes":0,"rotating_component_pass":0,"rotating_component_width_s":0.0,"rotating_component_error_s":0.0,"rotating_component_checked":0,"rotating_component_culled":0,"rotating_component_nodes":0,"rotating_component_possible_pairs":0,"prism_pass":0,"prism_lifted":0,"prism_vertical_culled":0,"prism_excluded_first":0,"prism_width_s":0.0,"prism_error_s":0.0,"prism_max_delay_s":0.0,"prism_checked":0,"prism_culled":0,"triangle_pass":0,"triangle_component_pairs":0,"triangle_pairs":0,"triangle_culled":0,"triangle_tested":0,"triangle_separated":0,"triangle_candidate":0,"triangle_uncertain":0,"triangle_degenerate":0,"triangle_native_hits":0,"triangle_surface_separated_pairs":0,"triangle_surface_candidate_pairs":0,"triangle_surface_uncertain_pairs":0,"full_mesh_reports":[],"temporal_reports":[]}
	var k=ui.make_physical_preview("Chuva intensa" if wet else "Seco")
	if k==null:report.valid=false;return report
	for tick in range(30):
		if not k.step_tick():report.valid=false;break
		report.ticks+=1
		var h:Dictionary=k.state[Planar.KEY].last
		var before:String=k.sporting_hash()
		var trace_bytes:PackedByteArray=var_to_bytes(h)
		for event in h.events:
			if event.impulses.is_empty():continue
			var time:float=float(event.time_s)
			var rows:Array=view.physical_rows(k.state.cars,h,time)
			if rows.size()!=24 or not view.render_physical_rows(rows,int(rows[0].id),0.0):
				report.valid=false;continue
			var poses:Dictionary={}
			for row in rows:
				var node:Node3D=view.track_3d.live_cars.get(int(row.id))
				var target:Vector3=view.track_3d.track_point_to_world(row.route_point)+Vector3(0,expected_ground_anchor(float(row.physical_distance_mm)),0)
				var expected_drs:float=-0.48 if bool(row.drs_active) else 0.0
				if not is_instance_valid(node) or not node.visible or node.position.distance_to(target)>=0.0002 or absf(float(node.drs_flap.rotation.x)-expected_drs)>0.000001:
					report.valid=false;continue
				report.drs_checks+=1
				poses[int(row.id)]=[node.transform,node.chassis.transform,node.drs_flap.transform]
			for impulse in event.impulses:
				var a:Dictionary=Planar.sample_motion(h,int(impulse.a_id),time)
				var b:Dictionary=Planar.sample_motion(h,int(impulse.b_id),time)
				if a.is_empty() or b.is_empty() or absf(physical_gap(a,b,view.total))>0.0006:
					report.valid=false;continue
				var model_a:Node3D=view.track_3d.live_cars.get(int(impulse.a_id))
				var model_b:Node3D=view.track_3d.live_cars.get(int(impulse.b_id))
				if not is_instance_valid(model_a) or not is_instance_valid(model_b):
					report.valid=false;continue
				native_component_weather=1 if wet else 0
				native_component_index=int(report.impulses)+1
				var measured:Dictionary=hull_gap_report(model_a,model_b)
				if measured.is_empty():report.valid=false;continue
				report.impulses+=1
				if str(impulse.axis)=="vx_mm_s":report.rear+=1
				elif str(impulse.axis)=="vy_mm_s":report.side+=1
				else:report.valid=false
				var gap:float=float(measured.hull_gap)
				report.vertices+=int(measured.vertices)
				var sweep:Dictionary=measured.rigid_sweep
				if bool(sweep.get("valid",false)):
					report.rigid_sweep_pass+=1
					report.rigid_sweep_max_error_s=maxf(float(report.rigid_sweep_max_error_s),float(sweep.error_s))
					report.rigid_sweep_min_time_s=minf(float(report.rigid_sweep_min_time_s),float(sweep.time_s))
					report.rigid_sweep_max_time_s=maxf(float(report.rigid_sweep_max_time_s),float(sweep.time_s))
				else:report.valid=false
				var compound:Dictionary=measured.compound
				if bool(compound.get("valid",false)):
					report.compound_pass+=1
					report.compound_hits+=int(compound.hit)
					report.compound_checked+=int(compound.checked)
					report.compound_culled+=int(compound.culled)
					report.compound_vertices+=int(compound.vertices)
					report.compound_error_s=maxf(float(report.compound_error_s),float(compound.error_s))
				else:report.valid=false
				var rotating_component:Dictionary=compound.get("rotating",{})
				if bool(rotating_component.get("valid",false)):
					report.rotating_component_pass+=1
					report.rotating_component_width_s=maxf(float(report.rotating_component_width_s),float(rotating_component.width_s))
					report.rotating_component_error_s=maxf(float(report.rotating_component_error_s),float(rotating_component.error_s))
					report.rotating_component_checked+=int(rotating_component.checked)
					report.rotating_component_culled+=int(rotating_component.culled)
					report.rotating_component_nodes+=int(rotating_component.nodes)
					report.rotating_component_possible_pairs+=int(rotating_component.possible_first_pairs)
				else:
					report.valid=false
					print("HYPER30651_ROTATING_COMPONENT_FAILURE "+JSON.stringify(rotating_component))
				var prism:Dictionary=rotating_component.get("prism",{})
				if bool(prism.get("valid",false)):
					report.prism_pass+=1;report.prism_lifted+=int(prism.lifted)
					report.prism_vertical_culled+=int(prism.vertical_culled);report.prism_excluded_first+=int(prism.excluded_planar_first)
					report.prism_width_s=maxf(float(report.prism_width_s),float(prism.width_s));report.prism_error_s=maxf(float(report.prism_error_s),float(prism.error_s))
					report.prism_max_delay_s=maxf(float(report.prism_max_delay_s),float(prism.delay_s))
					report.prism_checked+=int(prism.checked);report.prism_culled+=int(prism.culled)
				else:
					report.valid=false
					print("HYPER30651_PRISM_FAILURE "+JSON.stringify(prism))
				var triangle:Dictionary=compound.get("triangle",{})
				if bool(triangle.get("valid",false)):
					report.triangle_pass+=1
					for key in ["component_pairs","triangle_pairs","culled","tested","separated","candidate","uncertain","degenerate","native_hits","surface_separated_pairs","surface_candidate_pairs","surface_uncertain_pairs"]:
						var target_key:String="triangle_"+key if key!="triangle_pairs" else "triangle_pairs"
						report[target_key]+=int(triangle[key])
				else:
					report.valid=false
					print("HYPER30651_TRIANGLE_FAILURE "+JSON.stringify(triangle))
				var full_mesh:Dictionary=compound.get("full_mesh",{})
				report.full_mesh_reports.append(full_mesh)
				print("HYPER30651_FULL_INTERVAL_BEGIN "+JSON.stringify({"weather":"wet" if wet else "dry","index":int(report.impulses)}))
				var temporal:Dictionary=full_interval_probe(model_a,model_b,prism,full_mesh.get("seed_pair",[]))
				temporal["index"]=int(report.impulses)
				temporal["tick"]=tick
				temporal["event_time_s"]=time
				temporal["a_id"]=int(impulse.a_id);temporal["b_id"]=int(impulse.b_id)
				temporal["axis"]=str(impulse.axis)
				report.temporal_reports.append(temporal)
				print("HYPER30651_FULL_INTERVAL_PROBE "+JSON.stringify({"weather":"wet" if wet else "dry","report":temporal},"",true,true))
				if int(full_mesh.get("legacy_unresolved",0))>0:
					print("HYPER30651_SHORT_UNCERTAINTY "+JSON.stringify({"weather":"wet" if wet else "dry","index":int(report.impulses),"pairs":full_mesh.uncertain_pairs},"",true,true))
				if not bool(temporal.get("valid",false)):report.valid=false
				if not bool(full_mesh.get("valid",false)):
					report.valid=false
					print("HYPER30651_FULL_MESH_FAILURE "+JSON.stringify(full_mesh))
				var rotation:Dictionary=measured.rotation
				report.rotation_pass+=int(rotation.passed)
				report.rotation_width_s=maxf(float(report.rotation_width_s),float(rotation.max_bracket_s))
				report.rotation_error_s=maxf(float(report.rotation_error_s),float(rotation.max_oracle_error_s))
				report.rotation_nodes+=int(rotation.nodes)
				if int(rotation.passed)!=2:report.valid=false
				report.max_hull_gap_world=maxf(float(report.max_hull_gap_world),gap)
				report.min_hull_gap_world=minf(float(report.min_hull_gap_world),gap)
				report.max_box_gap_world=maxf(float(report.max_box_gap_world),float(measured.box_gap))
				if float(measured.box_gap)>0.0006:report.box_separated+=1
				if gap>0.0006:report.hull_separated+=1
				elif gap < -0.0006:report.hull_overlap_inconclusive+=1
				else:report.hull_touching+=1
			# Revisit the same timestamp after a different frame sample,
			# changing frame delta. Geometry must not depend on history.
			var other:float=0.2 if time<0.1 else 0.0
			var other_rows:Array=view.physical_rows(k.state.cars,h,other)
			if not view.render_physical_rows(other_rows,int(rows[0].id),0.137) or not view.render_physical_rows(rows,int(rows[0].id),0.019):
				report.valid=false
			for id in poses:
				var node:Node3D=view.track_3d.live_cars.get(id)
				var expected:Array=poses[id]
				if node.transform==expected[0] and node.chassis.transform==expected[1] and node.drs_flap.transform==expected[2]:report.seek_checks+=1
				else:report.valid=false
		if before!=k.sporting_hash() or trace_bytes!=var_to_bytes(k.state[Planar.KEY].last):report.valid=false
	if report.impulses==0:report.min_hull_gap_world=0.0
	report.valid=bool(report.valid) and int(report.impulses)==int(report.hull_separated)+int(report.hull_touching)+int(report.hull_overlap_inconclusive) and int(report.vertices)==int(report.impulses)*37976 and int(report.seek_checks)==int(report.drs_checks) and int(report.rigid_sweep_pass)==int(report.impulses) and int(report.compound_pass)==int(report.impulses)
	return report

func run()->void:
	var require_graphical:bool="--require-graphical" in OS.get_cmdline_user_args()
	if require_graphical and DisplayServer.get_name()=="headless":
		printerr("FAIL graphical display required");quit(1);return
	var captures:int=0;var synchronized_samples:int=0;var max_world_error:float=0.0
	var wheel_samples:int=0;var max_wheel_error:float=0.0
	var attitude_samples:int=0;var max_attitude_error:float=0.0
	var linkage_samples:int=0;var max_linkage_error:float=0.0
	var metric:Dictionary={};var legacy_metric:Dictionary={};var metric_ok:bool=false;var geometry:Dictionary={};var calibrated_geometry:Dictionary={};var envelope_samples:int=0;var envelope_overflow:int=0;var max_envelope_ratio:float=0.0
	var dimension_wheel_samples:int=0
	var ground_wheels:int=0;var ground_outside:int=0;var max_ground_error:float=0.0
	var sat_pass:int=sat_checks();var route_pairs:Dictionary={};var live_pairs:Dictionary={};var rendered_pairs:Dictionary=pair_report()
	var candidate_pass:int=0
	var curved_ok:bool=false;var curved_cases:int=0;var curved_live_cases:int=0;var strip_pairs:int=0
	var rigid_cases:Dictionary=rigid_sweep_cases();var rigid_event_pass:int=0;var rigid_event_error:float=0.0
	var full_mesh_reports:Array=[]
	var temporal_reports:Array=[]
	var triangle_test:Dictionary=triangle_cases();var triangle_totals:Dictionary={"pass":0,"component_pairs":0,"pairs":0,"culled":0,"tested":0,"separated":0,"candidate":0,"uncertain":0,"degenerate":0,"native_hits":0,"surface_separated_pairs":0,"surface_candidate_pairs":0,"surface_uncertain_pairs":0}
	var prism_test:Dictionary=prism_cases();var prism_pass:int=0;var prism_lifted:int=0;var prism_vertical_culled:int=0;var prism_excluded_first:int=0;var prism_width:float=0.0;var prism_error:float=0.0;var prism_delay:float=0.0;var prism_checked:int=0;var prism_culled:int=0
	var rotating_component_test:Dictionary=rotating_compound_cases();var rotating_component_pass:int=0;var rotating_component_width:float=0.0;var rotating_component_error:float=0.0;var rotating_component_checked:int=0;var rotating_component_culled:int=0;var rotating_component_nodes:int=0;var rotating_component_possible_pairs:int=0
	var rotation_test:Dictionary=rotation_cases();var rotation_pass:int=0;var rotation_width:float=0.0;var rotation_error:float=0.0;var rotation_nodes:int=0
	var compound_test:Dictionary=compound_cases();var compound_pass:int=0;var compound_hits:int=0;var compound_checked:int=0;var compound_culled:int=0;var compound_vertices:int=0;var compound_error:float=0.0
	var mesh_event_ticks:int=0;var mesh_event_impulses:int=0;var mesh_event_rear:int=0;var mesh_event_side:int=0;var mesh_event_vertices:int=0;var mesh_event_seek:int=0;var mesh_event_valid:bool=true
	var ui=Console.instantiate(); root.add_child(ui); await process_frame
	ui._start(); ui.running=false
	var ok:bool=ui.k.initialized and sat_pass==9 and int(rigid_cases.cases)==12 and int(rigid_cases.passed)==12 and int(rigid_cases.invalid)==4
	print("HYPER30651_RIGID_SWEEP "+JSON.stringify(rigid_cases))
	ok=ok and int(compound_test.passed)==7 and int(compound_test.invalid)==3
	print("HYPER30651_COMPOUND_SWEEP "+JSON.stringify(compound_test))
	ok=ok and int(rotation_test.passed)==8 and int(rotation_test.invalid)==3
	print("HYPER30651_ROTATING_SWEEP "+JSON.stringify(rotation_test))
	ok=ok and int(rotating_component_test.passed)==7 and int(rotating_component_test.invalid)==3
	print("HYPER30651_ROTATING_COMPOUND "+JSON.stringify(rotating_component_test))
	ok=ok and int(prism_test.passed)==7 and int(prism_test.invalid)==3
	print("HYPER30651_PRISM_SWEEP "+JSON.stringify(prism_test))
	ok=ok and int(triangle_test.cases)==9 and int(triangle_test.passed)==9 and int(triangle_test.invalid)==3 and float(triangle_test.max_time_error)<0.0000001
	print("HYPER30651_TRIANGLE_SWEEP "+JSON.stringify(triangle_test))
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
		legacy_metric=route_metric(projection)
		var original_points:PackedVector2Array=projection.points.duplicate()
		var original_starts:PackedFloat64Array=projection.lengths.duplicate()
		var original_profile:PackedByteArray=var_to_bytes(preview.state.track_profile)
		var normalized:Dictionary=View.metric_profile(preview.state.track_profile,int(preview.state.lap_length_mm))
		ok=ok and not normalized.is_empty() and not legacy_metric.is_empty()
		if not normalized.is_empty() and not legacy_metric.is_empty():
			projection.points=normalized.points;projection.lengths=normalized.lengths;projection.total=normalized.total
			metric=route_metric(projection)
			metric_ok=not metric.is_empty() and projection.lengths==original_starts and projection.points.size()==original_points.size() and var_to_bytes(preview.state.track_profile)==original_profile
			if not metric.is_empty():
				metric_ok=metric_ok and absf(float(metric.mean)-0.6)<0.000002 and absf(float(metric.long_min)-0.6)<0.0003 and absf(float(metric.long_max)-0.6)<0.0003
				# Uniform shape change: each closed segment keeps its
				# direction and scales by the one measured arc factor.
				var expected_factor:float=0.6/float(legacy_metric.mean)
				metric_ok=metric_ok and absf(float(normalized.factor)-expected_factor)<0.000002
				for i in range(original_points.size()):
					var j:int=(i+1)%original_points.size()
					var original_segment:Vector2=original_points[j]-original_points[i]
					var new_segment:Vector2=projection.points[j]-projection.points[i]
					metric_ok=metric_ok and new_segment.distance_to(original_segment*expected_factor)<0.001
			print("HYPER30651_LEGACY_ROUTE_METRIC "+JSON.stringify(legacy_metric))
			print("HYPER30651_ROUTE_METRIC "+JSON.stringify(metric))
		ok=ok and metric_ok and View.metric_profile([],5793000).is_empty() and View.metric_profile(preview.state.track_profile,0).is_empty()
		var map=Map.new()
		ok=ok and map.configure_metric_route(projection.points,projection.lengths,projection.total,{})
		for i in range(projection.points.size()):
			ok=ok and map.points[i]==projection.points[i]/1000.0
		for t in [0.0,0.05,0.1,0.15,0.2]:
			var field:Array=projection.physical_rows(preview.state.cars,trace,t)
			ok=ok and map.update_physical_rows(field,int(preview.state.cars[0].id)) and map.physical_positions.size()==24
			ok=ok and field.size()==24
			for row in field:
				var sample:Dictionary=Planar.sample_motion(trace,int(row.id),t)
				var center:Vector2=projection.point(float(sample.distance_mm)/projection.total)
				var direction:Vector2=row.route_direction
				var expected:Vector2=center+Vector2(-direction.y,direction.x)*float(sample.y_mm)/1000.0
				ok=ok and row.physical_motion and Vector2(row.route_point).distance_to(expected)<0.0002 and absf(float(row.physical_speed_mm_s)-float(sample.vx_mm_s))<0.000001
				ok=ok and map.physical_positions.has(int(row.id)) and Vector2(map.physical_positions.get(int(row.id),Vector2.ZERO)).distance_to(expected/1000.0)<0.0000002
		ok=ok and projection.physical_rows(preview.state.cars,trace,-0.1).is_empty() and projection.physical_rows(preview.state.cars,trace,0.21).is_empty()
		if metric_ok:
			route_pairs=route_pair_audit(projection)
			live_pairs=live_event_audit(ui,projection)
			ok=ok and int(route_pairs.pairs)==int(metric.segments)*18 and int(route_pairs.physical_touching)==int(metric.segments)*6
			ok=ok and bool(live_pairs.valid) and int(live_pairs.ticks)==60 and int(live_pairs.impulses)>0 and int(live_pairs.pairs)==int(live_pairs.impulses)
			ok=ok and bool(route_pairs.candidate_valid)
			for kind in PROJECTION_CANDIDATES:
				var synthetic:Dictionary=route_pairs.alternatives[kind]
				var live:Dictionary=live_pairs.alternatives[kind]
				var continuity:Dictionary=route_pairs.continuity[kind]
				var complete:bool=int(synthetic.pairs)==int(route_pairs.pairs) and int(live.pairs)==int(live_pairs.impulses) and int(continuity.cases)==int(metric.segments)*3
				for key in ["physical_separated","physical_touching","physical_overlap"]:
					complete=complete and synthetic[key]==route_pairs[key] and live[key]==live_pairs[key]
				complete=complete and is_finite(float(continuity.max_jump_world)) and is_finite(float(continuity.max_turn_rad))
				if complete:candidate_pass+=1
				ok=ok and complete
			ok=ok and candidate_pass==3
			var strip:Dictionary=route_pairs.strip
			curved_cases=int(route_pairs.curved.pairs);curved_live_cases=int(live_pairs.curved.pairs);strip_pairs=int(strip.pairs)
			curved_ok=int(strip.cells)==int(metric.segments) and int(strip.convex)==int(strip.cells) and int(strip.overlaps)==0 and strip_pairs==int(metric.segments)*(int(metric.segments)-1)/2 and curved_cases==int(route_pairs.pairs) and curved_live_cases==int(live_pairs.impulses) and curved_equivalent(route_pairs.curved) and curved_equivalent(live_pairs.curved)
			ok=ok and curved_ok
			print("HYPER30651_CURVED_FOOTPRINT "+JSON.stringify({"status":"PASS" if curved_ok else "FAIL","strip":strip,"route":route_pairs.curved,"live":live_pairs.curved}))
			print("HYPER30651_PROJECTION_CANDIDATES "+JSON.stringify({"route":route_pairs.alternatives,"live":live_pairs.alternatives,"continuity":route_pairs.continuity}))
			print("HYPER30651_ROUTE_PAIR_AUDIT "+JSON.stringify(route_pairs))
			print("HYPER30651_LIVE_EVENT_PROJECTION "+JSON.stringify(live_pairs))
		map.free();projection.free()
		ok=ok and preview.sporting_hash()==preview_hash and ui.k.sporting_hash()==hash_value
		if DisplayServer.get_name()!="headless":
			# Exercise actual UI/render path at a fixed clock, with two
			# weather conditions and real image readback from SubViewport.
			var capture_dir:String=OS.get_environment("APEX_PREVIEW_CAPTURE_DIR")
			if not metric.is_empty():
				geometry=geometry_audit(metric)
				calibrated_geometry=geometry_audit(metric,true)
			ok=ok and bool(geometry.get("ok",false)) and bool(calibrated_geometry.get("ok",false))
			ok=ok and int(calibrated_geometry.get("fit",0))==54 and int(calibrated_geometry.get("parts",0))==int(geometry.get("parts",-1)) and int(calibrated_geometry.get("vertices_per_model",0))==int(geometry.get("vertices_per_model",-1))
			print("HYPER30651_MESH_ENVELOPE "+JSON.stringify(geometry))
			print("HYPER30651_CALIBRATED_ENVELOPE "+JSON.stringify(calibrated_geometry))
			for wet in [false,true]:
				ui.weather.select(1 if wet else 0)
				ui._open_physical_preview();ui.preview_running=false
				await process_frame;await process_frame
				if not is_instance_valid(ui.preview_view) or ui.preview_kernel==null:
					ok=false;continue
				var view=ui.preview_view
				var actual_metric:Dictionary=route_metric(view)
				ok=ok and not actual_metric.is_empty() and absf(float(actual_metric.get("mean",0.0))-0.6)<0.000002
				ok=ok and ui.preview_map.points.size()==view.points.size()
				for i in range(view.points.size()):
					ok=ok and ui.preview_map.points[i]==view.points[i]/1000.0
				var triangles:PackedVector3Array=asphalt_triangles(view.track_3d)
				ok=ok and triangles.size()>=6 and triangles.size()%3==0
				for vertex in triangles:ok=ok and absf(float(vertex.y)-0.061)<0.000002
				var h:Dictionary=ui.preview_kernel.state[Planar.KEY].last
				var physical_hash:String=ui.preview_kernel.sporting_hash()
				var focus_id:int=int(ui.preview_kernel.state.cars[0].id)
				for t in [0.0,0.05,0.1,0.15,0.2]:
					ui.preview_time=t;ui._update_physical_preview(0.0)
					var rows:Array=view.physical_rows(ui.preview_kernel.state.cars,h,t)
					var sample:Dictionary=Planar.sample_motion(h,focus_id,t)
					var sync:bool=rows.size()==24 and ui.preview_map.physical_positions.size()==24 and view.track_3d.live_cars.size()==24
					sync=sync and int(ui.preview_sample.get("tick",-1))==int(h.tick) and float(ui.preview_sample.get("time_s",-1.0))==t and absf(float(ui.preview_sample.get("speed_kmh",-1.0))-float(sample.vx_mm_s)*0.0036)<0.000001
					sync=sync and ui.preview_label.text.contains("%.1f km/h" % (float(sample.vx_mm_s)*0.0036))
					for row in rows:
						var id:int=int(row.id)
						var node:Node3D=view.track_3d.live_cars.get(id)
						if not is_instance_valid(node):sync=false;continue
						var target:Vector3=view.track_3d.track_point_to_world(row.route_point)+Vector3(0,expected_ground_anchor(float(row.physical_distance_mm)),0)
						var error:float=node.position.distance_to(target)
						max_world_error=maxf(max_world_error,error)
						sync=sync and error<0.0002 and not view.track_3d.occupation.has(id) and node.visible
						var roll_expected:float=-float(row.physical_distance_mm)/370.0
						var wheel_ok:bool=node.wheel_spins.size()==4
						for wheel in node.wheel_spins:
							var roll_error:float=absf(angle_difference(float(wheel.rotation.x),roll_expected))
							max_wheel_error=maxf(max_wheel_error,roll_error)
							wheel_ok=wheel_ok and roll_error<0.000002
						if wheel_ok:wheel_samples+=1
						sync=sync and wheel_ok
						# Independent oracle directly from committed load state,
						# not from the computed render attitude dictionary.
						var car:Dictionary={}
						for candidate in ui.preview_kernel.state.cars:
							if int(candidate.id)==id:car=candidate;break
						var loads:Dictionary=car.get("tyres_304",car.dynamics.get("tyres_304",{}))
						var mass:int=int(h.actors[id].maneuver_budget.mass_kg)
						var pitch:float=atan2((float(loads.rl+loads.rr-loads.fl-loads.fr)-mass*9.81*0.08)/360000.0,3.1)
						var roll:float=atan2(float(loads.fl+loads.rl-loads.fr-loads.rr)/360000.0,1.5)
						var heave:float=-(float(loads.normal_n)-mass*9.81)/720000.0
						var expected_attitude:Vector3=Vector3(clampf(pitch,-0.035,0.035),0,clampf(roll,-0.035,0.035))
						var attitude_error:float=node.chassis.rotation.distance_to(expected_attitude)
						max_attitude_error=maxf(max_attitude_error,attitude_error)
						var attitude_ok:bool=attitude_error<0.0000001 and absf(float(node.chassis.position.y)*float(node.scale.y)-clampf(heave,-0.035,0.035)*0.6)<0.0000001
						if attitude_ok:attitude_samples+=1
						sync=sync and attitude_ok
						var linkage:Dictionary=linkage_certificate(node)
						var link_ok:bool=bool(node.get_meta("physical_linkage_ok",false)) and int(linkage.links)==8
						linkage_samples+=int(linkage.links)
						max_linkage_error=maxf(max_linkage_error,float(linkage.max_error))
						sync=sync and link_ok
						var bound:Dictionary=measure_meshes(node,false)
						if not bound.is_empty() and not metric.is_empty() and int(bound.parts)==int(geometry.get("parts",-1)):
							envelope_samples+=1
							var rx:float=maxf(absf(float(bound.lo.x)),absf(float(bound.hi.x)))*float(node.scale.x)/float(geometry.physical_half_width_world)
							var rz:float=maxf(absf(float(bound.lo.z)),absf(float(bound.hi.z)))*float(node.scale.z)/float(geometry.physical_half_length_world_min)
							var ratio:float=maxf(rx,rz)
							max_envelope_ratio=maxf(max_envelope_ratio,ratio)
							if ratio>1.0:envelope_overflow+=1
							sync=sync and ratio<=1.0
						else:sync=false
						var dimensions_ok:bool=dimensional_wheel_certificate(node)
						if dimensions_ok:dimension_wheel_samples+=1
						sync=sync and dimensions_ok
						var ground:Dictionary=ground_mesh_certificate(node,triangles)
						ground_wheels+=int(ground.wheels);ground_outside+=int(ground.outside)
						max_ground_error=maxf(max_ground_error,float(ground.max_error))
						sync=sync and int(ground.wheels)==4
						sync=sync and Vector2(ui.preview_map.physical_positions.get(id,Vector2.ZERO)).distance_to(Vector2(row.route_point)/1000.0)<0.0000002
					var pair_sample:Dictionary=rendered_pair_audit(rows,view.track_3d.live_cars,view.total)
					sync=sync and not pair_sample.is_empty() and int(pair_sample.get("pairs",0))==276
					for key in pair_sample:
						if str(key).begins_with("max_"):rendered_pairs[key]=maxf(float(rendered_pairs[key]),float(pair_sample[key]))
						elif str(key).begins_with("min_"):rendered_pairs[key]=minf(float(rendered_pairs[key]),float(pair_sample[key]))
						else:rendered_pairs[key]+=int(pair_sample[key])
					if sync:synchronized_samples+=1
					ok=ok and sync
					if t in [0.0,0.1,0.2]:
						await process_frame;await RenderingServer.frame_post_draw
						var image:Image=view.viewport_3d.get_texture().get_image()
						var valid_image:bool=image!=null and not image.is_empty() and image.get_width()>100 and image.get_height()>100
						if valid_image:
							var first:Color=image.get_pixel(0,0);var different:bool=false
							for yy in range(0,image.get_height(),16):
								for xx in range(0,image.get_width(),16):
									if image.get_pixel(xx,yy).is_equal_approx(first)==false:different=true
							valid_image=valid_image and different
						if valid_image and not capture_dir.is_empty():
							var filename:String="%s/%s_%03d.png" % [capture_dir,"wet" if wet else "dry",roundi(t*1000.0)]
							valid_image=image.save_png(filename)==OK
						if valid_image:captures+=1
						ok=ok and valid_image
				ok=ok and ui.preview_kernel.sporting_hash()==physical_hash and ui.k.sporting_hash()==hash_value
				var exact_events:Dictionary=exact_mesh_event_audit(ui,view,wet)
				mesh_event_valid=mesh_event_valid and bool(exact_events.valid)
				mesh_event_ticks+=int(exact_events.ticks);mesh_event_impulses+=int(exact_events.impulses)
				mesh_event_rear+=int(exact_events.rear);mesh_event_side+=int(exact_events.side)
				mesh_event_vertices+=int(exact_events.vertices);mesh_event_seek+=int(exact_events.seek_checks)
				rigid_event_pass+=int(exact_events.rigid_sweep_pass)
				rigid_event_error=maxf(rigid_event_error,float(exact_events.rigid_sweep_max_error_s))
				compound_pass+=int(exact_events.compound_pass);compound_hits+=int(exact_events.compound_hits)
				compound_checked+=int(exact_events.compound_checked);compound_culled+=int(exact_events.compound_culled)
				compound_vertices+=int(exact_events.compound_vertices);compound_error=maxf(compound_error,float(exact_events.compound_error_s))
				rotation_pass+=int(exact_events.rotation_pass);rotation_width=maxf(rotation_width,float(exact_events.rotation_width_s));rotation_error=maxf(rotation_error,float(exact_events.rotation_error_s));rotation_nodes+=int(exact_events.rotation_nodes)
				rotating_component_pass+=int(exact_events.rotating_component_pass);rotating_component_width=maxf(rotating_component_width,float(exact_events.rotating_component_width_s));rotating_component_error=maxf(rotating_component_error,float(exact_events.rotating_component_error_s))
				rotating_component_checked+=int(exact_events.rotating_component_checked);rotating_component_culled+=int(exact_events.rotating_component_culled);rotating_component_nodes+=int(exact_events.rotating_component_nodes);rotating_component_possible_pairs+=int(exact_events.rotating_component_possible_pairs)
				prism_pass+=int(exact_events.prism_pass);prism_lifted+=int(exact_events.prism_lifted);prism_vertical_culled+=int(exact_events.prism_vertical_culled);prism_excluded_first+=int(exact_events.prism_excluded_first)
				prism_width=maxf(prism_width,float(exact_events.prism_width_s));prism_error=maxf(prism_error,float(exact_events.prism_error_s));prism_delay=maxf(prism_delay,float(exact_events.prism_max_delay_s));prism_checked+=int(exact_events.prism_checked);prism_culled+=int(exact_events.prism_culled)
				for key in triangle_totals:triangle_totals[key]+=int(exact_events["triangle_"+key])
				full_mesh_reports.append_array(exact_events.full_mesh_reports)
				ok=ok and exact_events.temporal_reports.size()==int(exact_events.impulses) and int(exact_events.impulses)==(18 if wet else 19)
				temporal_reports.append_array(exact_events.temporal_reports)
				print("HYPER30651_EXACT_MESH_EVENTS "+JSON.stringify({"weather":"wet" if wet else "dry","report":exact_events}))
				ok=ok and ui.preview_kernel.sporting_hash()==physical_hash and ui.k.sporting_hash()==hash_value
				ui._close_physical_preview();await process_frame
			ok=ok and synchronized_samples==10 and captures==6 and wheel_samples==240 and attitude_samples==240 and linkage_samples==1920 and envelope_samples==240 and envelope_overflow==0 and dimension_wheel_samples==240 and ground_wheels==960 and ground_outside==0
			ok=ok and int(rendered_pairs.pairs)==2760
			ok=ok and mesh_event_valid and mesh_event_ticks==60 and mesh_event_impulses==int(live_pairs.impulses) and mesh_event_rear==int(live_pairs.rear) and mesh_event_side==int(live_pairs.side) and mesh_event_vertices==mesh_event_impulses*37976 and mesh_event_seek>0 and rigid_event_pass==mesh_event_impulses and rigid_event_error<0.000002
			ok=ok and compound_pass==37 and compound_hits>0 and compound_checked+compound_culled==37*9604 and compound_vertices==37*37976 and compound_error<0.000002
			ok=ok and rotation_pass==74 and rotation_width<0.000002 and rotation_error<0.000002 and rotation_nodes>0
			ok=ok and rotating_component_pass==37 and rotating_component_width<0.000002 and rotating_component_error<0.000002 and rotating_component_checked+rotating_component_culled==37*9604 and rotating_component_nodes>0 and rotating_component_possible_pairs>=37
			ok=ok and prism_pass==37 and prism_lifted==37 and prism_width<0.000002 and prism_error<0.000002 and prism_vertical_culled>0 and prism_checked+prism_culled==37*9604
			ok=ok and int(triangle_totals.pass)==37 and int(triangle_totals.component_pairs)>=37 and int(triangle_totals.pairs)>0 and int(triangle_totals.pairs)==int(triangle_totals.culled)+int(triangle_totals.tested) and int(triangle_totals.tested)==int(triangle_totals.separated)+int(triangle_totals.candidate)+int(triangle_totals.uncertain)+int(triangle_totals.degenerate) and int(triangle_totals.component_pairs)==int(triangle_totals.surface_separated_pairs)+int(triangle_totals.surface_candidate_pairs)+int(triangle_totals.surface_uncertain_pairs)
			var full_totals:Dictionary={"pass":0,"cases":full_mesh_reports.size(),"parts":0,"vertices":0,"triangles":0,"degenerate":0,"degenerate_pairs":0,"degenerate_culled":0,"degenerate_candidates":0,"degenerate_separated":0,"degenerate_unresolved":0,"pairs":0,"culled":0,"candidates":0,"separated":0,"witnesses":0,"unresolved":0,"native_initial":0,"native_contradictions":0,"nodes":0,"build_us":0,"query_us":0,"narrow_us":0,"box_us":0,"tree_us":0,"reused":0,"matched":0,"reference_tree_us":0,"reference_query_us":0,"legacy_unresolved":0,"refined_separated":0,"refinement_nodes":0}
			for r in full_mesh_reports:
				if bool(r.get("valid",false)):full_totals.pass+=1
				for key in full_totals:
					if not key in ["pass","cases"]:full_totals[key]+=int(r.get(key,0))
			ok=ok and int(full_totals.cases)==37 and int(full_totals.pass)==37 and int(full_totals.parts)==37*196 and int(full_totals.vertices)==37*37976 and int(full_totals.triangles)==37*57856 and int(full_totals.degenerate_pairs)==int(full_totals.degenerate_culled)+int(full_totals.degenerate_separated) and int(full_totals.degenerate_unresolved)==0 and int(full_totals.pairs)==37*836829184 and int(full_totals.pairs)==int(full_totals.culled)+int(full_totals.candidates) and int(full_totals.candidates)==int(full_totals.separated)+int(full_totals.witnesses)+int(full_totals.unresolved) and int(full_totals.native_contradictions)==0 and int(full_totals.reused)==36 and int(full_totals.matched)==36 and int(full_totals.candidates)==50954 and int(full_totals.witnesses)==305 and int(full_totals.legacy_unresolved)==2 and int(full_totals.refined_separated)==2 and int(full_totals.unresolved)==0 and int(full_totals.separated)==50649
			var temporal_totals:Dictionary={"cases":temporal_reports.size(),"pass":0,"total":0,"excluded":0,"tested":0,"seed_checks":0,"seed_valid":0,"witnesses":0,"native_witnesses":0,"unresolved":0,"degenerate_tested":0,"max_width_s":0.0,"min_upper_s":0.2,"max_upper_s":0.0,"max_evaluations":0,"build_us":0,"query_us":0,"rear":0,"side":0,"legacy_unresolved":0,"refined_separated":0,"refinement_nodes":0}
			for r in temporal_reports:
				if bool(r.get("valid",false)):temporal_totals.pass+=1
				for key in ["total","excluded","tested","seed_checks","witnesses","unresolved","degenerate_tested","build_us","query_us","legacy_unresolved","refined_separated","refinement_nodes"]:
					temporal_totals[key]+=int(r.get(key,0))
				temporal_totals.seed_valid+=int(bool(r.get("seed_valid",false)))
				temporal_totals.native_witnesses+=int(bool(r.get("native_witness",false)))
				temporal_totals.max_evaluations=maxi(int(temporal_totals.max_evaluations),int(r.get("tested",0))+int(r.get("seed_checks",0)))
				if r.get("axis","")=="vx_mm_s":temporal_totals.rear+=1
				elif r.get("axis","")=="vy_mm_s":temporal_totals.side+=1
				if r.get("status","")=="CONTACT_BRACKET":
					temporal_totals.max_width_s=maxf(float(temporal_totals.max_width_s),float(r.upper_s)-float(r.lower_s))
					temporal_totals.min_upper_s=minf(float(temporal_totals.min_upper_s),float(r.upper_s))
					temporal_totals.max_upper_s=maxf(float(temporal_totals.max_upper_s),float(r.upper_s))
			ok=ok and int(temporal_totals.cases)==37 and int(temporal_totals.pass)==37 and int(temporal_totals.total)==37*836829184 and int(temporal_totals.tested)+int(temporal_totals.excluded)==int(temporal_totals.total) and int(temporal_totals.max_evaluations)<=100000 and float(temporal_totals.max_width_s)<0.000002 and int(temporal_totals.rear)==6 and int(temporal_totals.side)==31 and int(temporal_totals.legacy_unresolved)==7 and int(temporal_totals.refined_separated)==7 and int(temporal_totals.unresolved)==0 and int(temporal_totals.tested)==175294 and int(temporal_totals.witnesses)==249
			print("HYPER30651_FULL_INTERVAL_TOTALS "+JSON.stringify(temporal_totals))
			print("HYPER30651_FULL_MESH_WINDOW "+JSON.stringify(full_totals))
			print("HYPER30651_TRIANGLE_PRISM_AUDIT "+JSON.stringify(triangle_totals))
			print("HYPER30651_RENDERED_PAIR_AUDIT "+JSON.stringify(rendered_pairs))
			if require_graphical:ok=ok and not capture_dir.is_empty()

	var ground_phase:Dictionary=ground_phase_checks()
	ok=ok and int(ground_phase.cases)==97 and int(ground_phase.pass)==97 and bool(ground_phase.seek)
	var dimensions_restored:bool=dimension_restore_checks()
	ok=ok and dimensions_restored
	var linkage_report:Dictionary=linkage_checks()
	ok=ok and int(linkage_report.cases)==27 and int(linkage_report.passed)==27 and int(linkage_report.links)==216 and bool(linkage_report.restored) and bool(linkage_report.rejected) and bool(linkage_report.neutral_ok) and int(linkage_report.neutral_links)==8 and int(linkage_report.upper_count)==4 and int(linkage_report.lower_count)==4
	var attitude:Dictionary=attitude_checks()
	ok=ok and int(attitude.cases)==7 and int(attitude.passed)==7 and bool(attitude.invalid)
	var wheels:Dictionary=wheel_checks()
	ok=ok and int(wheels.cases)==7 and int(wheels.passed)==7 and bool(wheels.stopped) and bool(wheels.direction)
	var clock:Dictionary=clock_checks(ui)
	for failure in clock.failures:printerr("FAIL ",failure)
	ok=ok and int(clock.passed)==int(clock.cases) and int(clock.cases)==3 and bool(clock.disk)
	ok=ok and ui.k.sporting_hash()==hash_value and var_to_bytes(ui.k.queue.export_state())==original_queue and ui.checkpoint_path==original_path
	print("HYPER30651_PHYSICAL_PREVIEW "+JSON.stringify({"status":"PASS" if ok else "FAIL","graphical":DisplayServer.get_name()!="headless","synchronized_samples":synchronized_samples,"captures":captures,"max_world_error":max_world_error,"wheel_samples":wheel_samples,"max_wheel_error_rad":max_wheel_error,"wheel_cases":wheels.cases,"wheel_pass":wheels.passed,"wheel_stopped":wheels.stopped,"wheel_direction":wheels.direction,"attitude_cases":attitude.cases,"attitude_pass":attitude.passed,"attitude_invalid":attitude.invalid,"attitude_samples":attitude_samples,"max_attitude_error_rad":max_attitude_error,"linkage_cases":linkage_report.cases,"linkage_pass":linkage_report.passed,"linkage_analytic_links":linkage_report.links,"linkage_restored":linkage_report.restored,"linkage_rejected":linkage_report.rejected,"linkage_neutral_ok":linkage_report.neutral_ok,"linkage_neutral_links":linkage_report.neutral_links,"linkage_upper_count":linkage_report.upper_count,"linkage_lower_count":linkage_report.lower_count,"linkage_samples":linkage_samples,"max_linkage_error":max_linkage_error,"max_linkage_analytic_error":linkage_report.max_error,"route_segments":int(metric.get("segments",0)),"metric_ok":metric_ok,"metric_mean":float(metric.get("mean",0.0)),"metric_min":float(metric.get("long_min",0.0)),"metric_max":float(metric.get("long_max",0.0)),"legacy_metric_mean":float(legacy_metric.get("mean",0.0)),"geometry_cases":int(geometry.get("cases",0)),"geometry_pass":int(geometry.get("passed",0)),"geometry_ok":bool(geometry.get("ok",false)),"envelope_samples":envelope_samples,"envelope_overflow":envelope_overflow,"max_envelope_ratio":max_envelope_ratio,"calibrated_cases":int(calibrated_geometry.get("cases",0)),"calibrated_fit":int(calibrated_geometry.get("fit",0)),"calibrated_ratio":float(calibrated_geometry.get("max_conservative_ratio",0.0)),"dimensions_restored":dimensions_restored,"dimension_wheel_samples":dimension_wheel_samples,"ground_phase_cases":ground_phase.cases,"ground_phase_pass":ground_phase.pass,"ground_phase_seek":ground_phase.seek,"max_ground_phase_error":ground_phase.max_error,"ground_wheels":ground_wheels,"ground_outside":ground_outside,"max_ground_error":max_ground_error,"sat_pass":sat_pass,"projection_candidate_pass":candidate_pass,"curved_footprint_ok":curved_ok,"curved_cases":curved_cases,"curved_live_cases":curved_live_cases,"strip_pairs":strip_pairs,"mesh_event_valid":mesh_event_valid,"mesh_event_ticks":mesh_event_ticks,"mesh_event_impulses":mesh_event_impulses,"mesh_event_rear":mesh_event_rear,"mesh_event_side":mesh_event_side,"mesh_event_vertices":mesh_event_vertices,"mesh_event_seek":mesh_event_seek,"rigid_sweep_cases":rigid_cases.cases,"rigid_sweep_pass":rigid_cases.passed,"rigid_sweep_invalid":rigid_cases.invalid,"rigid_sweep_max_time_error":rigid_cases.max_time_error,"rigid_event_pass":rigid_event_pass,"rigid_event_error_s":rigid_event_error,"compound_cases":compound_test.cases,"compound_case_pass":compound_test.passed,"compound_invalid":compound_test.invalid,"compound_pass":compound_pass,"compound_hits":compound_hits,"compound_checked":compound_checked,"compound_culled":compound_culled,"compound_vertices":compound_vertices,"compound_error_s":compound_error,"rotation_cases":rotation_test.cases,"rotation_case_pass":rotation_test.passed,"rotation_invalid":rotation_test.invalid,"rotation_pass":rotation_pass,"rotation_width_s":rotation_width,"rotation_error_s":rotation_error,"rotation_nodes":rotation_nodes,"rotating_component_cases":rotating_component_test.cases,"rotating_component_case_pass":rotating_component_test.passed,"rotating_component_invalid":rotating_component_test.invalid,"rotating_component_pass":rotating_component_pass,"rotating_component_width_s":rotating_component_width,"rotating_component_error_s":rotating_component_error,"rotating_component_checked":rotating_component_checked,"rotating_component_culled":rotating_component_culled,"rotating_component_nodes":rotating_component_nodes,"rotating_component_possible_pairs":rotating_component_possible_pairs,"prism_cases":prism_test.cases,"prism_case_pass":prism_test.passed,"prism_invalid":prism_test.invalid,"prism_pass":prism_pass,"prism_lifted":prism_lifted,"prism_vertical_culled":prism_vertical_culled,"prism_excluded_first":prism_excluded_first,"prism_width_s":prism_width,"prism_error_s":prism_error,"prism_max_delay_s":prism_delay,"prism_checked":prism_checked,"prism_culled":prism_culled,"triangle_cases":triangle_test.cases,"triangle_case_pass":triangle_test.passed,"triangle_invalid":triangle_test.invalid,"triangle_max_time_error":triangle_test.max_time_error,"triangle_totals":triangle_totals,"route_pair_cases":int(route_pairs.get("pairs",0)),"live_event_ticks":int(live_pairs.get("ticks",0)),"live_event_impulses":int(live_pairs.get("impulses",0)),"live_event_valid":bool(live_pairs.get("valid",false)),"rendered_pair_cases":int(rendered_pairs.pairs),"scope":"controlled_preview_projection_and_state_isolation","clock_cases":clock.cases,"clock_pass":clock.passed,"checkpoint_file":clock.disk,"failures":clock.failures}))
	quit(0 if ok else 1)
