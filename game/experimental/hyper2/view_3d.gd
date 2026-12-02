extends SubViewportContainer
## Adapter reusing the original procedural cars, scenery, cameras and visual solver.
## No writable reference to the kernel. Hyper pits use stationary loss, not pit geometry.
const Track=preload("res://scripts/track_3d.gd")
const Planar=preload("res://experimental/hyper2/contact_planar_live_30651.gd")
const Tyres=preload("res://experimental/hyper2/tyres_304.gd")
const PitRoute=preload("res://experimental/hyper2/pit_route_live_3065.gd")
const PitTopo=preload("res://experimental/hyper2/pit_topology_3065.gd")
var pit_net:Dictionary={}
func configure_pit(net:Dictionary)->void:
	pit_net=net
	if pit_net.is_empty():return
	if is_instance_valid(track_3d.pit_complex):track_3d.pit_complex.hide()
	var root3:=Node3D.new();root3.name="IndependentPitRoad";track_3d.course_root.add_child(root3)
	var routes:Array=[pit_net.pit];routes.append_array(pit_net.spurs.values())
	var scale_value:float=float(net.profile_scale_milli)/1000000.0
	for route in routes:
		for i in range(route.points.size()-1):
			var a:Vector3=track_3d._to_world(Vector2(route.points[i])*scale_value)
			var b:Vector3=track_3d._to_world(Vector2(route.points[i+1])*scale_value)
			var mesh:=BoxMesh.new();mesh.size=Vector3(5.5,0.035,a.distance_to(b))
			var node:=MeshInstance3D.new();node.mesh=mesh;root3.add_child(node);node.position=(a+b)*0.5+Vector3(0,0.02,0)
			node.rotation.y=atan2(b.x-a.x,b.z-a.z)
			var material:=StandardMaterial3D.new();material.albedo_color=Color("414952");node.material_override=material
var viewport_3d: SubViewport
var track_3d: Node3D
var points: PackedVector2Array=[]
var lengths: PackedFloat64Array=[]
var total: float=0.0
var team_colors: Dictionary={}
var camera_style: String="aerial"
var previous: Dictionary={}
var targets: Dictionary={}
var selected_id: int=-1
var age: float=0.0
var duration: float=0.25
func _ready()->void:
	stretch=true
	viewport_3d=SubViewport.new(); viewport_3d.own_world_3d=true; viewport_3d.render_target_update_mode=SubViewport.UPDATE_WHEN_VISIBLE; add_child(viewport_3d)
	track_3d=Track.new(); viewport_3d.add_child(track_3d)
func configure(raw: Array,title_text: String,teams: Array,colors: Dictionary)->void:
	pit_net={}
	points.clear(); lengths.clear(); total=0; previous.clear(); targets.clear(); team_colors=colors.duplicate()
	for p in raw:
		if p is Array and p.size()==2:
			var v:=Vector2(float(p[0])*1100.0,float(p[1])*900.0)
			if points.is_empty() or points[-1]!=v: points.append(v)
	if points.size()>2 and points[0]==points[-1]: points.remove_at(points.size()-1)
	if points.size()<3: return
	# Core 2's closed Chaikin road construction, in its expected coordinate space.
	for iteration in range(3):
		var rounded: PackedVector2Array=[]
		for i in range(points.size()):
			var a: Vector2=points[i]; var b: Vector2=points[(i+1)%points.size()]
			rounded.append(a.lerp(b,0.25)); rounded.append(a.lerp(b,0.75))
		points=rounded
	for i in range(points.size()):
		lengths.append(total); total+=points[i].distance_to(points[(i+1)%points.size()])
	var route: PackedVector2Array=points.duplicate(); route.append(points[0]); track_3d.set_track_data(route,title_text,teams)
func configure_profile(profile:Array,lap:int,title_text:String,teams:Array,colors:Dictionary)->void:
	pit_net={}
	points.clear();lengths.clear();previous.clear();targets.clear();team_colors=colors.duplicate();total=float(lap)
	for sample in profile:
		points.append(Vector2(float(sample.x)/1000.0,float(sample.y)/1000.0));lengths.append(float(sample.start_mm))
	var route:PackedVector2Array=points.duplicate();route.append(points[0]);track_3d.set_track_data(route,title_text,teams)
## E-V2C2A: metric normalization for the independent physical preview.
## The schematic profile's arc is shorter than the sporting lap.
## Expand the complete closed polyline uniformly around its centroid;
## never change the kernel profile, start_mm, lap length or sporting
## distance. The resulting route is in metres before WORLD_SCALE.
## This preserves the schematic shape, not surveyed track geometry.
static func metric_profile(profile:Array,lap:int)->Dictionary:
	if lap<=0 or profile.size()<3:return {}
	var route:PackedVector2Array=[];var starts:PackedFloat64Array=[]
	var center:=Vector2.ZERO
	var previous_start:float=-1.0
	for sample in profile:
		var v:=Vector2(float(sample.x)/1000.0,float(sample.y)/1000.0)
		var start:float=float(sample.start_mm)
		if not v.is_finite() or not is_finite(start) or start<=previous_start or start>=float(lap):return {}
		route.append(v);starts.append(start);center+=v;previous_start=start
	if starts[0]!=0.0:return {}
	center/=float(route.size())
	var arc:float=0.0
	for i in range(route.size()):
		var length:float=route[i].distance_to(route[(i+1)%route.size()])
		if length<=0.0:return {}
		arc+=length
	var factor:float=float(lap)/1000.0/arc
	if not is_finite(factor) or factor<=0.0:return {}
	for i in range(route.size()):route[i]=center+(route[i]-center)*factor
	return {"points":route,"lengths":starts,"total":float(lap),"factor":factor}

func configure_metric_profile(profile:Array,lap:int,title_text:String,teams:Array,colors:Dictionary)->bool:
	var metric:Dictionary=metric_profile(profile,lap)
	if metric.is_empty() or not is_instance_valid(track_3d):return false
	pit_net={}
	points=metric.points;lengths=metric.lengths;total=metric.total
	previous.clear();targets.clear();team_colors=colors.duplicate()
	var route:PackedVector2Array=points.duplicate();route.append(points[0])
	track_3d.set_track_data(route,title_text,teams)
	return true

func point(progress: float)->Vector2:
	if total<=0: return Vector2.ZERO
	var target: float=fposmod(progress,1.0)*total
	var i: int=clampi(lengths.bsearch(target,true)-1,0,points.size()-1)
	var b: Vector2=points[(i+1)%points.size()]
	var end_mm:float=total if i==points.size()-1 else lengths[i+1]
	return points[i].lerp(b,clampf((target-lengths[i])/maxf(0.00001,end_mm-lengths[i]),0,1))
func feed(cars: Array,id: int,interval: float=0.25)->void:
	previous=targets; targets={}; age=0.0; duration=maxf(0.01,interval); selected_id=id
	for car in cars:
		if car.finished or (car.pit_stage!="TRACK" and (pit_net.is_empty() or not car.has(PitRoute.ACTOR))): continue
		var lane: float=float({"LEFT":-2.2,"RIGHT":2.2,"CENTER":0.0}.get(str(car.racecraft.lane),0.0))
		if car.has("mega_30"):lane=float(car.mega_30.lateral_mm)/1000.0
		targets[int(car.id)]={"id":int(car.id),"team":str(car.team),"color":str(team_colors.get(str(car.team),"#bbbbbb")),"progress":float(car.progress_units)/1000000.0,"race_lane":lane,"grid":int(car.grid),"tire":str(car.tire),"drs_active":bool(car.hyper.drs_active),"combat_target_id":int(car.racecraft.target_id),"combat_state":str({"ATTACK":"attacking","SIDE_BY_SIDE":"duel","PREPARE":"preparing"}.get(str(car.racecraft.phase),"clear")),"finished":false}
		if not pit_net.is_empty() and car.has(PitRoute.ACTOR):
			var a:Dictionary=car[PitRoute.ACTOR]
			var r:Dictionary=pit_net.spurs[str(car.team)] if a.phase in ["DOCK","SERVICE","RELEASE","UNDOCK"] else pit_net.pit
			var s:int=int(a.spur_mm) if a.phase in ["DOCK","SERVICE","RELEASE","UNDOCK"] else int(a.s_mm)
			var row:Dictionary=targets[int(car.id)]
			row["physical_pit"]=true
			row["pit_position"]=PitTopo.point_at(r,s)*float(pit_net.profile_scale_milli)/1000000.0
			row["pit_direction"]=(PitTopo.point_at(r,s+1000)-PitTopo.point_at(r,s-1000)).normalized()
			row["pit_stage"]="service" if a.phase=="SERVICE" else ("safety_hold" if a.phase=="RELEASE" else ("queue" if a.phase=="QUEUE" else "exit"))
			row["race_lane"]=0.0
func _process(delta:float)->void:
	if not is_visible_in_tree() or total<=0:return
	if targets.is_empty():
		if not previous.is_empty():track_3d.set_race_cars([],selected_id,delta);previous.clear()
		return
	age+=delta
	var alpha: float=clampf(age/duration,0,1)
	var field: Array=[]; var selected: Dictionary={}; var rival: Variant=null
	for id in targets:
		var row: Dictionary=targets[id].duplicate(); var old: Dictionary=previous.get(id,row)
		# Interpolate only within the observed interval. No extrapolation across a pit/seek.
		if absf(float(row.progress)-float(old.progress))<0.20:
			row.progress=lerpf(float(old.progress),float(row.progress),alpha)
			row.race_lane=lerpf(float(old.race_lane),float(row.race_lane),alpha)
		row.route_point=point(float(row.progress)); row.route_direction=(point(float(row.progress)+0.0008)-point(float(row.progress)-0.0008)).normalized()
		if bool(row.get("physical_pit",false)):
			row.route_point=row.pit_position
			if bool(old.get("physical_pit",false)):row.route_point=Vector2(old.pit_position).lerp(Vector2(row.pit_position),alpha)
			row.route_direction=row.pit_direction
		field.append(row)
		if int(id)==selected_id: selected=row
	track_3d.set_race_cars(field,selected_id,delta)
	if selected.is_empty(): selected=field[0]
	if targets.has(int(selected.combat_target_id)) and str(selected.combat_state) in ["attacking","duel"]: rival=point(float(targets[int(selected.combat_target_id)].progress))
	var style: String=camera_style
	if style=="director": style="battle" if rival!=null else "aerial"
	track_3d.set_broadcast_view(selected.route_point,selected.route_direction,rival,style,delta,int(selected.id))

## E-V1B1: explicit, read-only physical projection for controlled TRACK
## preview. The input trace is from a committed tick, not inferred
## from the previous rendered pose. The legacy feed remains untouched.
func physical_rows(cars:Array,trace:Dictionary,t:float)->Array:
	if total<=0.0 or points.size()<3 or trace.get("motion_schema")!=1:return []
	var field:Array=[]
	for car in cars:
		if bool(car.finished) or str(car.pit_stage)!="TRACK":return []
		var id:int=int(car.id)
		var sample:Dictionary=Planar.sample_motion(trace,id,t)
		if sample.is_empty():return []
		var progress:float=float(sample.distance_mm)/total
		var center:Vector2=point(progress)
		var direction:Vector2=(point(progress+0.0008)-point(progress-0.0008)).normalized()
		if direction.length_squared()<0.000001:return []
		var loads:Dictionary=car.get(Tyres.KEY,car.dynamics.get(Tyres.KEY,{}))
		if not Tyres.valid(loads):return []
		var attitude:Dictionary=Track.physical_load_attitude(loads,int(trace.actors[id].maneuver_budget.mass_kg))
		if attitude.is_empty():return []
		var lane:float=float(sample.y_mm)/1000.0
		# Profile coordinates are metres; the same world scale is
		# subsequently applied to both the centreline and lateral offset.
		var offset:Vector2=Vector2(-direction.y,direction.x)*lane
		field.append({"id":id,"team":str(car.team),"color":str(team_colors.get(str(car.team),"#bbbbbb")),"progress":progress,"race_lane":lane,"grid":int(car.grid),"tire":str(car.tire),"drs_active":bool(car.hyper.drs_active),"combat_target_id":int(car.racecraft.target_id),"combat_state":str(car.racecraft.phase),"finished":false,"route_point":center+offset,"route_direction":direction,"physical_motion":true,"physical_distance_mm":float(sample.distance_mm),"physical_speed_mm_s":float(sample.vx_mm_s),"physical_lateral_speed_mm_s":float(sample.vy_mm_s),"physical_attitude":attitude})
	return field

func show_physical(cars:Array,trace:Dictionary,t:float,id:int,delta:float)->bool:
	return render_physical_rows(physical_rows(cars,trace,t),id,delta)

func render_physical_rows(field:Array,id:int,delta:float)->bool:
	if not is_instance_valid(track_3d) or field.is_empty():return false
	var focus:Dictionary=field[0]
	for row in field:
		if int(row.id)==id:focus=row;break
	track_3d.set_race_cars(field,id,maxf(0.0,delta))
	for row in field:
		var model:Node3D=track_3d.live_cars.get(int(row.id))
		if not is_instance_valid(model) or not bool(model.get_meta("physical_linkage_ok",false)):return false
	var rival:Variant=null
	for row in field:
		if int(row.id)==int(focus.combat_target_id) and str(focus.combat_state) in ["ATTACK","SIDE_BY_SIDE"]:rival=row.route_point;break
	var style:String=camera_style
	if style=="director":style="battle" if rival!=null else "aerial"
	track_3d.set_broadcast_view(focus.route_point,focus.route_direction,rival,style,maxf(0.0,delta),int(focus.id))
	return true
