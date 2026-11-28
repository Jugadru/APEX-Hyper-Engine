extends RefCounted
## REV3 candidate: conservative release reservation for the existing stationary
## equivalent pit model. No pit teleport, force, or physical lane geometry.
const KEY:="pit_release_3065"
const MIN_GAP_MM:=10000
const HORIZON_MS:=1800
const MAX_SPEED:=106000
static func initial()->Dictionary:
	return {"schema":1,"held_ticks":0,"released":0,"max_hold_ticks":0,"waiting":{}}
static func clearance(car:Dictionary,roster:Array,lap:int)->bool:
	var own:int=int(car.dynamics.distance_mm)
	for other in roster:
		if int(other.id)==int(car.id) or bool(other.finished) or str(other.pit_stage)!="TRACK":continue
		var delta:int=posmod(int(other.dynamics.distance_mm)-own+lap/2,lap)-lap/2
		var speed:int=clampi(int(other.dynamics.speed_mm_s),0,MAX_SPEED)
		# Conservative all-corridor reservation: pit geometry is not available.
		if delta>=0 and delta<=MIN_GAP_MM:return false
		if delta<0 and -delta<=MIN_GAP_MM+speed*HORIZON_MS/1000:return false
	return true
static func request(x:Dictionary,car:Dictionary,roster:Array,lap:int)->bool:
	var key:String=str(car.id)
	if not clearance(car,roster,lap):
		x.held_ticks=int(x.held_ticks)+1
		x.waiting[key]=int(x.waiting.get(key,0))+1
		x.max_hold_ticks=maxi(int(x.max_hold_ticks),int(x.waiting[key]))
		return false
	x.waiting.erase(key)
	x.released=int(x.released)+1
	return true
static func valid(x:Variant,roster:Array,tick:int)->bool:
	if not x is Dictionary or not x.has_all(initial().keys()):return false
	if typeof(x.schema)!=TYPE_INT or x.schema!=1 or not x.waiting is Dictionary:return false
	for key in ["held_ticks","released","max_hold_ticks"]:
		if typeof(x[key])!=TYPE_INT or int(x[key])<0 or int(x[key])>tick*30:return false
	if int(x.max_hold_ticks)>int(x.held_ticks) or int(x.max_hold_ticks)>tick:return false
	var ids:Dictionary={}
	for car in roster:ids[str(car.id)]=car
	var sum:int=0
	for key in x.waiting:
		if not ids.has(key) or str(ids[key].pit_stage)!="PIT_OUT" or int(ids[key].hyper.pit_remaining)!=0:return false
		if typeof(x.waiting[key])!=TYPE_INT or int(x.waiting[key])<1 or int(x.waiting[key])>int(x.max_hold_ticks):return false
		sum+=int(x.waiting[key])
	return sum<=int(x.held_ticks)
