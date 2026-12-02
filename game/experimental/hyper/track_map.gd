extends Control
## Presentation only: normalized polyline and distances read from snapshots.
const PitRoute=preload("res://experimental/hyper2/pit_route_live_3065.gd")
var pit_net:Dictionary={}
var pit_cars:Dictionary={}
func feed_pit(state:Dictionary)->void:
	pit_net=state.get(PitRoute.KEY,{}).get("net",{})
	pit_cars.clear()
	if not pit_net.is_empty():
		for car in state.cars:
			if car.has(PitRoute.ACTOR):pit_cars[int(car.id)]=PitRoute.position(pit_net,car[PitRoute.ACTOR],str(car.team))*float(pit_net.profile_scale_milli)/1000000000.0
	queue_redraw()
var points: PackedVector2Array = []
var lengths: PackedFloat32Array = []
var total: float = 0.0
var rows: Array = []
var colors: Dictionary = {}
var selected_id: int = -1
var physical_positions:Dictionary={}
func configure(raw: Array, team_colors: Dictionary) -> void:
	points.clear(); lengths.clear(); total = 0.0; colors = team_colors.duplicate()
	for p in raw:
		if p is Array and p.size() == 2:
			var v := Vector2(float(p[0]), float(p[1]))
			if points.is_empty() or v != points[-1]: points.append(v)
	if points.size() < 2: return
	for i in range(points.size()):
		lengths.append(total)
		total += points[i].distance_to(points[(i+1)%points.size()])
	queue_redraw()
func configure_profile(profile:Array,lap:int,team_colors:Dictionary)->void:
	points.clear();lengths.clear();total=float(lap);colors=team_colors.duplicate()
	for sample in profile:
		points.append(Vector2(float(sample.x)/1000000.0,float(sample.y)/1000000.0));lengths.append(float(sample.start_mm))
	queue_redraw()
## Only the isolated metric preview uses this route. Both the map
## polyline and physical row positions come from the same 3D metres.
func configure_metric_route(route:PackedVector2Array,starts:PackedFloat64Array,lap:float,team_colors:Dictionary)->bool:
	if route.size()<3 or route.size()!=starts.size() or lap<=0.0:return false
	var converted:PackedVector2Array=[]
	var offsets:PackedFloat32Array=[]
	for i in range(route.size()):
		if not route[i].is_finite() or not is_finite(starts[i]):return false
		converted.append(route[i]/1000.0);offsets.append(starts[i])
	points=converted;lengths=offsets;total=lap;colors=team_colors.duplicate()
	pit_net={};pit_cars.clear();physical_positions.clear();rows=[]
	queue_redraw()
	return true

func update_rows(data: Array, id: int) -> void:
	physical_positions.clear()
	rows = data; selected_id = id; queue_redraw()

## The preview receives the exact same sampled rows as the 3D view.
## Map coordinates are kilometres, whereas the 3D route uses metres.
## Do not infer a second trajectory from quantized race progress.
func update_physical_rows(data:Array,id:int)->bool:
	var positions:Dictionary={};var field:Array=[]
	if data.is_empty():return false
	for row in data:
		if not bool(row.get("physical_motion",false)) or typeof(row.get("route_point"))!=TYPE_VECTOR2 or not Vector2(row.route_point).is_finite() or positions.has(int(row.id)):return false
		positions[int(row.id)]=Vector2(row.route_point)/1000.0
		field.append({"id":int(row.id),"team":str(row.team),"progress":float(row.progress)*1000000.0,"retired":false})
	physical_positions=positions
	rows=field;selected_id=id;queue_redraw()
	return true
func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO,size),Color("11161c"))
	if points.size() < 2 or total <= 0.0: return
	var lo: Vector2 = points[0]; var hi: Vector2 = points[0]
	for p in points: lo = lo.min(p); hi = hi.max(p)
	var extent: Vector2 = hi-lo
	var scale_value: float = minf((size.x-60)/maxf(extent.x,0.01),(size.y-60)/maxf(extent.y,0.01))
	if scale_value <= 0: return
	var offset: Vector2 = (size-extent*scale_value)/2-lo*scale_value
	var screen_points: PackedVector2Array = []
	for p in points: screen_points.append(p*scale_value+offset)
	screen_points.append(screen_points[0])
	draw_polyline(screen_points,Color("303b45"),16.0,true)
	draw_polyline(screen_points,Color("9aa4ae"),2.0,true)
	if not pit_net.is_empty():
		var routes:Array=[pit_net.pit]
		routes.append_array(pit_net.spurs.values())
		for route in routes:
			var line:PackedVector2Array=[]
			for p in route.points:line.append(Vector2(p)*float(pit_net.profile_scale_milli)/1000000000.0*scale_value+offset)
			draw_polyline(line,Color("57636e"),5.0,true)
			draw_polyline(line,Color("d2ad54"),1.0,true)
	draw_circle(screen_points[0],7,Color.WHITE)
	for row in rows:
		var target: float = fposmod(float(row.progress)/1000000.0,1.0)*total
		var idx: int = 0
		while idx+1 < lengths.size() and lengths[idx+1] <= target: idx += 1
		var end: int = (idx+1)%points.size()
		var segment: float = (total if end==0 else float(lengths[end]))-float(lengths[idx])
		var v: Vector2 = screen_points[idx].lerp(screen_points[end],clampf((target-lengths[idx])/maxf(0.00001,segment),0.0,1.0))
		if physical_positions.has(int(row.id)):v=Vector2(physical_positions[int(row.id)])*scale_value+offset
		elif pit_cars.has(int(row.id)):v=pit_cars[int(row.id)]*scale_value+offset
		var color: Color = Color(str(colors.get(row.team,"#b1b8c2")))
		if bool(row.retired): color = Color("686868")
		draw_circle(v,7,color)
		if int(row.id) == selected_id: draw_arc(v,11,0,TAU,24,Color("ff8126"),3,true)
