extends RefCounted
## E-V2C3C2B3B1: fixed-orientation 3D triangle surface CCD.
## Binary64 scalar SAT, including in-plane axes for coplanar triangles.
## Linear relative translation only. CONTACT_CANDIDATE is a numerical
## intersection witness, not a solid-body manifold or impulse.
## Degenerate triangles and near misses fail closed.
const EPS:float=0.0000001

static func diff(a:Vector3,b:Vector3)->Array:
	return [float(a.x)-float(b.x),float(a.y)-float(b.y),float(a.z)-float(b.z)]

static func cross(a:Array,b:Array)->Array:
	return [float(a[1])*float(b[2])-float(a[2])*float(b[1]),float(a[2])*float(b[0])-float(a[0])*float(b[2]),float(a[0])*float(b[1])-float(a[1])*float(b[0])]

static func dot(a:Array,b:Array)->float:
	return float(a[0])*float(b[0])+float(a[1])*float(b[1])+float(a[2])*float(b[2])

static func unit(a:Array)->Array:
	var n:float=sqrt(dot(a,a))
	if n<=0.00000000000001 or not is_finite(n):return []
	return [float(a[0])/n,float(a[1])/n,float(a[2])/n]

static func edges(t:PackedVector3Array)->Array:
	if t.size()!=3:return []
	for p in t:
		if not p.is_finite():return []
	var out:Array=[]
	for i in range(3):
		var e:Array=unit(diff(t[(i+1)%3],t[i]))
		if e.is_empty():return []
		out.append(e)
	if unit(cross(out[0],out[1])).is_empty():return []
	return out

static func projection(t:PackedVector3Array,origin:Vector3,axis:Array)->Array:
	var lo:float=INF;var hi:float=-INF
	for p in t:
		var d:float=dot(diff(p,origin),axis)
		lo=minf(lo,d);hi=maxf(hi,d)
	return [lo,hi]

static func sweep(a:PackedVector3Array,b:PackedVector3Array,v:Vector3,duration:float)->Dictionary:
	if not v.is_finite() or not is_finite(duration) or duration<0.0 or duration>2.0:return {"status":"INVALID"}
	var ea:Array=edges(a);var eb:Array=edges(b)
	if ea.is_empty() or eb.is_empty():return {"status":"DEGENERATE_OR_INVALID"}
	var na:Array=unit(cross(ea[0],ea[1]));var nb:Array=unit(cross(eb[0],eb[1]))
	var axes:Array=[na,nb]
	for x in ea:
		axes.append(cross(na,x))
		for y in eb:axes.append(cross(x,y))
	for y in eb:axes.append(cross(nb,y))
	var enter:float=0.0;var leave:float=duration
	var outer_enter:float=0.0;var outer_leave:float=duration
	var exact:bool=true
	var velocity:Array=[float(v.x),float(v.y),float(v.z)]
	for raw in axes:
		var n:Array=unit(raw)
		if n.is_empty():continue
		var ia:Array=projection(a,a[0],n);var ib:Array=projection(b,a[0],n)
		var lo:float=float(ia[0])-float(ib[1]);var hi:float=float(ia[1])-float(ib[0])
		var speed:float=dot(velocity,n)
		if speed==0.0:
			if lo>EPS or hi< -EPS:return {"status":"SEPARATED"}
			if lo>0.0 or hi<0.0:exact=false
			continue
		var t0:float=lo/speed;var t1:float=hi/speed
		enter=maxf(enter,minf(t0,t1));leave=minf(leave,maxf(t0,t1))
		var q0:float=(lo-EPS)/speed;var q1:float=(hi+EPS)/speed
		outer_enter=maxf(outer_enter,minf(q0,q1));outer_leave=minf(outer_leave,maxf(q0,q1))
		if outer_enter>outer_leave:return {"status":"SEPARATED"}
	if not exact or enter>leave:return {"status":"UNRESOLVED","lower_s":outer_enter,"upper_s":outer_leave}
	return {"status":"CONTACT_CANDIDATE","lower_s":outer_enter,"time_s":enter,"leave_s":leave}
