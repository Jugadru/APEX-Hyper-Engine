extends RefCounted
## E3B2A: isolated binary64 planar swept-rectangle impulse oracle.
## Translational, axis-aligned, frictionless, constant velocity between impacts.
## No yaw, steering force, acceleration, route boundary or live state mutation.
const C=preload("res://experimental/hyper2/contact_3065.gd")
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const DT:=0.2
const GE:=0.000001
const VE:=0.000001
const TE:=0.000000000001

static func valid(a:Variant)->bool:
	if not a is Dictionary or not a.has_all(["id","mass_kg","x_mm","y_mm","vx_mm_s","vy_mm_s"]):return false
	if typeof(a.id)!=TYPE_INT or int(a.id)<0 or typeof(a.mass_kg)!=TYPE_INT or int(a.mass_kg)<R.MIN_MASS_KG or int(a.mass_kg)>R.MAX_MASS_KG:return false
	for key in ["x_mm","y_mm","vx_mm_s","vy_mm_s"]:
		if typeof(a[key]) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(float(a[key])):return false
	return absf(float(a.x_mm))<=30000000.0 and absf(float(a.y_mm))<=100000.0 and float(a.vx_mm_s)>=0.0 and float(a.vx_mm_s)<=R.MAX_SPEED_MM_S and absf(float(a.vy_mm_s))<=1400.0

## Interval in which one relative coordinate is within the two body extents.
## Values are seconds, coordinates mm. No float32 vectors in this oracle.
static func slab(d:float,v:float,extent:float)->Array:
	if v==0.0:return [-INF,INF] if absf(d)<=extent else []
	var t0:float=(-extent-d)/v
	var t1:float=(extent-d)/v
	return [minf(t0,t1),maxf(t0,t1)]

static func energy(a:Dictionary)->float:
	return 0.5*int(a.mass_kg)*(float(a.vx_mm_s)*float(a.vx_mm_s)+float(a.vy_mm_s)*float(a.vy_mm_s))/1000000.0

static func momentum(a:Dictionary,b:Dictionary,key:String)->float:
	return int(a.mass_kg)*float(a[key])+int(b.mass_kg)*float(b[key])

static func advance(a:Dictionary,t:float)->void:
	a.x_mm=float(a.x_mm)+float(a.vx_mm_s)*t
	a.y_mm=float(a.y_mm)+float(a.vy_mm_s)*t

static func free_result(a:Dictionary,b:Dictionary,status:String,time:float=-1.0)->Dictionary:
	advance(a,DT);advance(b,DT)
	return {"status":status,"time_s":time,"actors":[a,b],"impulses":0,"dissipated_j":0.0}

## Pair ordering is canonical by identity; normal points from A to B.
## At a simultaneous corner entry the physical contact normal is ambiguous;
## return an explicit unsupported status instead of choosing an arbitrary axis.
static func step(first:Dictionary,second:Dictionary,restitution:int=0)->Dictionary:
	if not valid(first) or not valid(second) or int(first.id)==int(second.id) or restitution<0 or restitution>1000:return {"status":"INVALID_INPUT"}
	var a:Dictionary=(first if int(first.id)<int(second.id) else second).duplicate(true)
	var b:Dictionary=(second if int(first.id)<int(second.id) else first).duplicate(true)
	var dx:float=float(b.x_mm)-float(a.x_mm);var dy:float=float(b.y_mm)-float(a.y_mm)
	var dvx:float=float(b.vx_mm_s)-float(a.vx_mm_s);var dvy:float=float(b.vy_mm_s)-float(a.vy_mm_s)
	if absf(dx)<C.LENGTH_MM and absf(dy)<C.WIDTH_MM:return {"status":"INITIAL_PENETRATION"}
	var sx:Array=slab(dx,dvx,C.LENGTH_MM);var sy:Array=slab(dy,dvy,C.WIDTH_MM)
	if sx.is_empty() or sy.is_empty():return free_result(a,b,"NO_CONTACT")
	var lo:float=maxf(0.0,maxf(float(sx[0]),float(sy[0])))
	var hi:float=minf(DT,minf(float(sx[1]),float(sy[1])))
	if lo>hi+TE or lo>DT:return free_result(a,b,"NO_CONTACT")
	var t:float=lo
	var x:float=dx+dvx*t;var y:float=dy+dvy*t
	var on_x:bool=absf(absf(x)-C.LENGTH_MM)<=GE
	var on_y:bool=absf(absf(y)-C.WIDTH_MM)<=GE
	var nx:float=signf(x) if on_x else 0.0
	var ny:float=signf(y) if on_y else 0.0
	var close_x:bool=on_x and nx*dvx< -VE
	var close_y:bool=on_y and ny*dvy< -VE
	if on_x and on_y:
		if close_x and close_y:return {"status":"UNSUPPORTED_CORNER_NORMAL","time_s":t}
		# A stationary/separating face at a corner prevents interior overlap.
		return free_result(a,b,"TANGENT_TOUCH",t)
	if not close_x and not close_y:return free_result(a,b,"TANGENT_TOUCH",t)
	if close_x:ny=0.0
	else:nx=0.0
	var mass_a:int=int(a.mass_kg);var mass_b:int=int(b.mass_kg)
	var px:float=momentum(a,b,"vx_mm_s");var py:float=momentum(a,b,"vy_mm_s")
	var k0:float=energy(a)+energy(b)
	var closure:float=-(nx*dvx+ny*dvy)
	var reduced:float=float(mass_a)*mass_b/(mass_a+mass_b)
	var e:float=float(restitution)/1000.0
	var impulse:float=(1.0+e)*reduced*closure
	advance(a,t);advance(b,t)
	var at_contact:Array=[a.duplicate(true),b.duplicate(true)]
	a.vx_mm_s=float(a.vx_mm_s)-nx*impulse/mass_a
	a.vy_mm_s=float(a.vy_mm_s)-ny*impulse/mass_a
	b.vx_mm_s=float(b.vx_mm_s)+nx*impulse/mass_b
	b.vy_mm_s=float(b.vy_mm_s)+ny*impulse/mass_b
	var loss:float=0.5*reduced*closure*closure*(1.0-e*e)/1000000.0
	var k1:float=energy(a)+energy(b)
	var px1:float=momentum(a,b,"vx_mm_s");var py1:float=momentum(a,b,"vy_mm_s")
	var separating:float=nx*(float(b.vx_mm_s)-float(a.vx_mm_s))+ny*(float(b.vy_mm_s)-float(a.vy_mm_s))
	if absf(px1-px)>0.0001 or absf(py1-py)>0.0001 or absf(k0-k1-loss)>0.00001 or absf(separating-e*closure)>VE:return {"status":"NUMERICAL_FAILURE"}
	advance(a,DT-t);advance(b,DT-t)
	var gap:float=nx*(float(b.x_mm)-float(a.x_mm))+ny*(float(b.y_mm)-float(a.y_mm))
	if gap<(C.LENGTH_MM if close_x else C.WIDTH_MM)-GE:return {"status":"NUMERICAL_FAILURE"}
	var compatible:bool=true
	for actor in [a,b]:
		if float(actor.vx_mm_s)<0.0 or float(actor.vx_mm_s)>R.MAX_SPEED_MM_S or absf(float(actor.vy_mm_s))>1400.0 or absf(float(actor.y_mm))>2200.0:compatible=false
	return {"status":"CONTACT","time_s":t,"normal_x":nx,"normal_y":ny,"impulse_ns":impulse/1000.0,"impulses":1,"actors": [a,b],"at_contact":at_contact,"dissipated_j":loss,"energy_before_j":k0,"energy_after_j":k1,"momentum_x_before_kg_mm_s":px,"momentum_x_after_kg_mm_s":px1,"momentum_y_before_kg_mm_s":py,"momentum_y_after_kg_mm_s":py1,"normal_end_gap_mm":gap,"live_bounds_compatible":compatible}
