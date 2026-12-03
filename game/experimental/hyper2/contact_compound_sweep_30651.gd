extends RefCounted
## E-V2C3C2B1: union of convex component projections, fixed orientation.
## Conservative swept AABB broad phase and continuous SAT narrow phase.
## Component identity is retained; no impulses or state mutation.
const S=preload("res://experimental/hyper2/contact_rigid_sweep_30651.gd")
const F=preload("res://experimental/hyper2/contact_planar_forced_30651.gd")
const EPS:float=0.00000001

static func prepare(parts:Array)->Array:
	if parts.is_empty() or parts.size()>256:return []
	var result:Array=[];var ids:Dictionary={}
	for part in parts:
		if not part is Dictionary or typeof(part.get("id"))!=TYPE_INT or not part.get("poly") is PackedVector2Array:return []
		var id:int=part.id;var poly:PackedVector2Array=part.poly
		if ids.has(id) or not S.convex(poly):return []
		ids[id]=true
		var box:=Rect2(poly[0],Vector2.ZERO)
		for v in poly:box=box.expand(v)
		result.append({"id":id,"poly":poly,"box":box})
	result.sort_custom(func(a:Dictionary,b:Dictionary)->bool:return int(a.id)<int(b.id))
	return result

static func displacement_bounds(v:float,a:float,t:float)->Array:
	var end:float=F.travel(v,a,t)
	var lo:float=minf(0.0,end);var hi:float=maxf(0.0,end)
	if a!=0.0:
		var turn:float=-v/a
		if turn>0.0 and turn<t:
			var d:float=F.travel(v,a,turn)
			lo=minf(lo,d);hi=maxf(hi,d)
	return [lo,hi]

static func sweep(a:Array,b:Array,v:Vector2,acc:Vector2,duration:float)->Dictionary:
	if not is_finite(duration) or duration<0.0 or duration>2.0 or not v.is_finite() or not acc.is_finite():return {"status":"INVALID"}
	var pa:Array=prepare(a);var pb:Array=prepare(b)
	if pa.is_empty() or pb.is_empty():return {"status":"INVALID"}
	var x:Array=displacement_bounds(v.x,acc.x,duration)
	var y:Array=displacement_bounds(v.y,acc.y,duration)
	var best:float=INF;var hits:Array=[];var checked:int=0;var culled:int=0
	var penetrating:bool=false
	for right in pb:
		var box:Rect2=right.box
		# Use binary64 scalar sums instead of rounding an expanded Rect2.
		var left_x:float=float(box.position.x)+float(x[0])
		var right_x:float=float(box.end.x)+float(x[1])
		var bottom:float=float(box.position.y)+float(y[0])
		var top:float=float(box.end.y)+float(y[1])
		for left in pa:
			var bound:Rect2=left.box
			if right_x<float(bound.position.x)-EPS or left_x>float(bound.end.x)+EPS or top<float(bound.position.y)-EPS or bottom>float(bound.end.y)+EPS:
				culled+=1;continue
			checked+=1
			var h:Dictionary=S.sweep(left.poly,right.poly,v,acc,duration)
			if h.status=="INVALID":return {"status":"INVALID"}
			if h.status=="NO_CONTACT":continue
			var t:float=h.time_s
			if t<best-EPS:
				best=t;hits.clear();penetrating=false
			if absf(t-best)<=EPS:
				best=minf(best,t)
				h["a_id"]=left.id;h["b_id"]=right.id
				hits.append(h)
				penetrating=penetrating or h.status=="INITIAL_OVERLAP"
	if hits.is_empty():return {"status":"NO_CONTACT","time_s":duration,"hits":[],"checked":checked,"culled":culled}
	# Stable order independent of supplied part ordering.
	hits.sort_custom(func(a:Dictionary,b:Dictionary)->bool:
		return int(a.a_id)<int(b.a_id) if int(a.a_id)!=int(b.a_id) else int(a.b_id)<int(b.b_id))
	return {"status":"INITIAL_OVERLAP" if penetrating else "CONTACT","time_s":best,"hits":hits,"checked":checked,"culled":culled}
