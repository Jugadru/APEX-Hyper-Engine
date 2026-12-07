extends RefCounted
## E-V2C3C2A: continuous SAT for two fixed-orientation convex polygons.
## Inputs are world-plane vertices at t=0 and relative translation
## of B against A, q(t)=v*t+a*t*t/2. No response, rotation, curved
## trajectory approximation, or sporting mutation is performed here.
## Scalars use binary64; vertex storage has Godot Vector2 precision.
const F=preload("res://experimental/hyper2/contact_planar_forced_30651.gd")
const EPS:float=0.00000001

static func convex(poly:PackedVector2Array)->bool:
	if poly.size()<3 or poly.size()>4096:return false
	var winding:float=0.0
	for i in range(poly.size()):
		var a:Vector2=poly[i];var b:Vector2=poly[(i+1)%poly.size()];var c:Vector2=poly[(i+2)%poly.size()]
		if not a.is_finite():return false
		var x:float=float(b.x)-float(a.x);var y:float=float(b.y)-float(a.y)
		var u:float=float(c.x)-float(b.x);var v:float=float(c.y)-float(b.y)
		if x*x+y*y<0.0000000000000001:return false
		var cross:float=x*v-y*u
		if absf(cross)>0.0000001:
			var sign_value:float=signf(cross)
			if winding!=0.0 and winding!=sign_value:return false
			winding=sign_value
	if winding==0.0:return false
	# Check every vertex against every directed edge; rejects
	# self-intersecting star polygons as well as local concavity.
	for i in range(poly.size()):
		var a:Vector2=poly[i];var b:Vector2=poly[(i+1)%poly.size()]
		var x:float=float(b.x)-float(a.x);var y:float=float(b.y)-float(a.y)
		for p in poly:
			if winding*(x*(float(p.y)-float(a.y))-y*(float(p.x)-float(a.x))) < -0.0000001:return false
	return true

static func interval(poly:PackedVector2Array,origin:Vector2,nx:float,ny:float)->Array:
	var lo:float=INF;var hi:float=-INF
	for p in poly:
		var d:float=(float(p.x)-float(origin.x))*nx+(float(p.y)-float(origin.y))*ny
		lo=minf(lo,d);hi=maxf(hi,d)
	return [lo,hi]

static func axes(a:PackedVector2Array,b:PackedVector2Array,v:Vector2,acc:Vector2)->Array:
	var result:Array=[]
	for p in [a,b]:
		for i in range(p.size()):
			var u:Vector2=p[i];var w:Vector2=p[(i+1)%p.size()]
			var dx:float=float(w.x)-float(u.x);var dy:float=float(w.y)-float(u.y)
			var length:float=sqrt(dx*dx+dy*dy)
			var nx:float=-dy/length;var ny:float=dx/length
			var ia:Array=interval(a,a[0],nx,ny);var ib:Array=interval(b,a[0],nx,ny)
			result.append({"nx":nx,"ny":ny,"lo":float(ia[0])-float(ib[1]),"hi":float(ia[1])-float(ib[0]),"v":nx*float(v.x)+ny*float(v.y),"a":nx*float(acc.x)+ny*float(acc.y)})
	return result

static func witness(rows:Array,t:float)->Dictionary:
	var maximum:float=-INF;var normal:=Vector2.ZERO;var rate:float=0.0
	for row in rows:
		var q:float=F.travel(float(row.v),float(row.a),t)
		var lower:float=float(row.lo)-q;var upper:float=q-float(row.hi)
		var gap:float=maxf(lower,upper)
		if gap>maximum:
			maximum=gap
			var side:float=1.0 if upper>=lower else -1.0
			normal=Vector2(float(row.nx)*side,float(row.ny)*side)
			rate=side*(float(row.v)+float(row.a)*t)
	return {"gap":maximum,"normal":normal,"normal_speed":rate}

static func sweep(a:PackedVector2Array,b:PackedVector2Array,v:Vector2,acc:Vector2,duration:float)->Dictionary:
	if not is_finite(duration) or duration<0.0 or duration>2.0 or not v.is_finite() or not acc.is_finite() or not convex(a) or not convex(b):return {"status":"INVALID"}
	var rows:Array=axes(a,b,v,acc)
	var first:Dictionary=witness(rows,0.0)
	if float(first.gap)<=EPS:
		first["status"]="INITIAL_OVERLAP" if float(first.gap)<-EPS else "CONTACT"
		first["time_s"]=0.0
		return first
	# Any change of separation classification is at a root on an axis.
	# Test every root including exits and tangencies, not only endpoints.
	var times:Array=[duration]
	for row in rows:
		for bound in [row.lo,row.hi]:
			times.append_array(F.roots(0.0,float(row.v),float(row.a),float(bound),duration))
	times.sort()
	for t in times:
		var hit:Dictionary=witness(rows,float(t))
		if float(hit.gap)<=EPS:
			hit["status"]="CONTACT";hit["time_s"]=float(t)
			return hit
	return {"status":"NO_CONTACT","time_s":duration}
