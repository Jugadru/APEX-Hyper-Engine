extends RefCounted
## Isolated triangle surface CCD; constant world-axis angular velocities,
## relative translation with constant acceleration. Units: world, seconds, rad/s.
## Numerical witnesses only; no solid containment, manifold or response.
const SPACE_EPS:float=0.0000001
const TIME_EPS:float=0.0000001
const MAX_NODES:int=65536
const Refine=preload("res://experimental/hyper2/contact_triangle_refine_30651.gd")

static func vec(v:Vector3)->Array:
	return [float(v.x),float(v.y),float(v.z)]
static func add(a:Array,b:Array)->Array:
	return [a[0]+b[0],a[1]+b[1],a[2]+b[2]]
static func sub(a:Array,b:Array)->Array:
	return [a[0]-b[0],a[1]-b[1],a[2]-b[2]]
static func mul(a:Array,s:float)->Array:
	return [a[0]*s,a[1]*s,a[2]*s]
static func dot(a:Array,b:Array)->float:
	return a[0]*b[0]+a[1]*b[1]+a[2]*b[2]
static func cross(a:Array,b:Array)->Array:
	return [a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]]
static func norm(a:Array)->float:
	return sqrt(dot(a,a))
static func unit(a:Array)->Array:
	var n:float=norm(a)
	return mul(a,1.0/n) if n>1e-14 and is_finite(n) else []
static func edges(t:Array)->Array:
	var e:Array=[]
	for i in range(3):
		var u:Array=unit(sub(t[(i+1)%3],t[i]))
		if u.is_empty():return []
		e.append(u)
	return [] if unit(cross(e[0],e[1])).is_empty() else e
static func prepare(t:PackedVector3Array)->Array:
	if t.size()!=3:return []
	var out:Array=[]
	for p in t:
		if not p.is_finite():return []
		out.append(vec(p))
	return [] if edges(out).is_empty() else out
static func radius(t:Array)->float:
	var r:float=0.0
	for p in t:r=maxf(r,norm(p))
	return r
static func rotate(p:Array,w:Array,t:float)->Array:
	var speed:float=norm(w)
	if speed==0.0 or t==0.0:return p
	var u:Array=mul(w,1.0/speed)
	var c:float=cos(speed*t);var s:float=sin(speed*t)
	return add(add(mul(p,c),mul(cross(u,p),s)),mul(u,dot(u,p)*(1.0-c)))
static func project(t:Array,n:Array)->Array:
	var lo:float=INF;var hi:float=-INF
	for p in t:
		var d:float=dot(p,n)
		lo=minf(lo,d);hi=maxf(hi,d)
	return [lo,hi]
static func gap(a:Array,b:Array)->float:
	# Recenter projection to reduce cancellation. Extra in-plane axes
	# are necessary for coplanar triangles and safe for all other cases.
	var origin:Array=a[0];var aa:Array=[];var bb:Array=[]
	for p in a:aa.append(sub(p,origin))
	for p in b:bb.append(sub(p,origin))
	var ea:Array=edges(aa);var eb:Array=edges(bb)
	if ea.is_empty() or eb.is_empty():return NAN
	var na:Array=unit(cross(ea[0],ea[1]));var nb:Array=unit(cross(eb[0],eb[1]))
	var axes:Array=[na,nb]
	for x in ea:
		axes.append(cross(na,x))
		for y in eb:axes.append(cross(x,y))
	for y in eb:axes.append(cross(nb,y))
	var g:float=-INF
	for raw in axes:
		var n:Array=unit(raw)
		if n.is_empty():continue
		var ia:Array=project(aa,n);var ib:Array=project(bb,n)
		g=maxf(g,maxf(ib[0]-ia[1],ia[0]-ib[1]))
	return g
static func sample(a:Array,b:Array,o:Array,v:Array,acc:Array,wa:Array,wb:Array,t:float)->float:
	var aa:Array=[];var bb:Array=[]
	var offset:Array=add(o,mul(add(v,mul(acc,0.5*t)),t))
	for p in a:aa.append(rotate(p,wa,t))
	for p in b:bb.append(add(rotate(p,wb,t),offset))
	return gap(aa,bb)
## Same Rodrigues operation order as rotate(), sharing only the
## triangle's common axis normalization and trigonometric values.
static func rotate_triangle(a:Array,w:Array,t:float)->Array:
	var speed:float=norm(w)
	if speed==0.0 or t==0.0:return a
	var u:Array=mul(w,1.0/speed)
	var c:float=cos(speed*t);var s:float=sin(speed*t)
	var result:Array=[]
	for p in a:
		result.append(add(add(mul(p,c),mul(cross(u,p),s)),mul(u,dot(u,p)*(1.0-c))))
	return result

## Three finite vertices; identical dot products and min/max order,
## without allocating two projection arrays for every SAT axis.
static func projected_gap(a:Array,b:Array,n:Array)->float:
	var a0:float=dot(a[0],n);var a1:float=dot(a[1],n);var a2:float=dot(a[2],n)
	var b0:float=dot(b[0],n);var b1:float=dot(b[1],n);var b2:float=dot(b[2],n)
	var al:float=minf(minf(a0,a1),a2);var ah:float=maxf(maxf(a0,a1),a2)
	var bl:float=minf(minf(b0,b1),b2);var bh:float=maxf(maxf(b0,b1),b2)
	return maxf(bl-ah,al-bh)

## A finite cutoff is used only for the interval exclusion predicate.
## A returned partial gap > cutoff already proves the same exclusion.
## Without that inequality all axes are evaluated, preserving witnesses.
static func gap_fast(a:Array,b:Array,cutoff:float=INF)->float:
	var origin:Array=a[0];var aa:Array=[];var bb:Array=[]
	for p in a:aa.append(sub(p,origin))
	for p in b:bb.append(sub(p,origin))
	var ea:Array=edges(aa);var eb:Array=edges(bb)
	if ea.is_empty() or eb.is_empty():return NAN
	var na:Array=unit(cross(ea[0],ea[1]));var nb:Array=unit(cross(eb[0],eb[1]))
	var axes:Array=[na,nb]
	for x in ea:
		axes.append(cross(na,x))
		for y in eb:axes.append(cross(x,y))
	for y in eb:axes.append(cross(nb,y))
	var g:float=-INF
	for raw in axes:
		var n:Array=unit(raw)
		if n.is_empty():continue
		g=maxf(g,projected_gap(aa,bb,n))
		if g>cutoff:return g
	return g

## Evaluate axes in the same order, generating each only when needed.
static func axis_gap(a:Array,b:Array,raw:Array)->float:
	var n:Array=unit(raw)
	return -INF if n.is_empty() else projected_gap(a,b,n)

static func gap_lazy(a:Array,b:Array,cutoff:float)->float:
	var origin:Array=a[0];var aa:Array=[];var bb:Array=[]
	for p in a:aa.append(sub(p,origin))
	for p in b:bb.append(sub(p,origin))
	var ea:Array=edges(aa);var eb:Array=edges(bb)
	if ea.is_empty() or eb.is_empty():return NAN
	var na:Array=unit(cross(ea[0],ea[1]));var nb:Array=unit(cross(eb[0],eb[1]))
	var g:float=axis_gap(aa,bb,na)
	if g>cutoff:return g
	g=maxf(g,axis_gap(aa,bb,nb))
	if g>cutoff:return g
	for x in ea:
		g=maxf(g,axis_gap(aa,bb,cross(na,x)))
		if g>cutoff:return g
		for y in eb:
			g=maxf(g,axis_gap(aa,bb,cross(x,y)))
			if g>cutoff:return g
	for y in eb:
		g=maxf(g,axis_gap(aa,bb,cross(nb,y)))
		if g>cutoff:return g
	return g

static func sample_fast(a:Array,b:Array,o:Array,v:Array,acc:Array,wa:Array,wb:Array,t:float,cutoff:float=INF,lazy_axes:bool=false)->float:
	var aa:Array=rotate_triangle(a,wa,t);var bb:Array=[]
	var offset:Array=add(o,mul(add(v,mul(acc,0.5*t)),t))
	for p in rotate_triangle(b,wb,t):bb.append(add(p,offset))
	return gap_lazy(aa,bb,cutoff) if lazy_axes else gap_fast(aa,bb,cutoff)

static func sweep(a:PackedVector3Array,b:PackedVector3Array,offset:Vector3,v:Vector3,acc:Vector3,wa:Vector3,wb:Vector3,duration:float,begin_s:float=0.0,optimize_sample:bool=false,optimize_cutoff:bool=false,optimize_lazy:bool=false)->Dictionary:
	if not offset.is_finite() or not v.is_finite() or not acc.is_finite() or not wa.is_finite() or not wb.is_finite() or not is_finite(duration) or duration<0.0 or duration>2.0 or not is_finite(begin_s) or begin_s<0.0 or begin_s>duration:return {"status":"INVALID"}
	var aa:Array=prepare(a);var bb:Array=prepare(b)
	if aa.is_empty() or bb.is_empty():return {"status":"DEGENERATE_OR_INVALID"}
	var o:Array=vec(offset);var vel:Array=vec(v);var ac:Array=vec(acc);var av:Array=vec(wa);var bv:Array=vec(wb)
	var ra:float=radius(aa);var rb:float=radius(bb)
	var speed:float=maxf(norm(vel),norm(add(vel,mul(ac,duration))))+norm(av)*ra+norm(bv)*rb
	# Restrict scale/angle to a documented numerical domain; never claim
	# separation when cancellation/argument reduction could dominate.
	var scale:float=ra+rb+norm(o)+speed*duration
	if not is_finite(scale) or scale>10000.0 or maxf(norm(av),norm(bv))*duration>10000.0:return {"status":"INVALID"}
	var first:float=sample_fast(aa,bb,o,vel,ac,av,bv,begin_s) if optimize_sample else sample(aa,bb,o,vel,ac,av,bv,begin_s)
	if not is_finite(first):return {"status":"UNRESOLVED","lower_s":begin_s,"upper_s":duration,"nodes":1}
	if first<=0.0:return {"status":"CONTACT_BRACKET","lower_s":begin_s,"upper_s":begin_s,"witness_gap":first,"nodes":1}
	if speed==0.0 or duration==begin_s:
		return {"status":"NO_CONTACT" if first>SPACE_EPS else "UNRESOLVED","lower_s":duration if first>SPACE_EPS else begin_s,"upper_s":duration,"nodes":1}
	var stack:Array=[[begin_s,duration]];var earliest:float=INF;var nodes:int=0
	while not stack.is_empty():
		var interval:Array=stack.pop_back();var lo:float=interval[0];var hi:float=interval[1];var mid:float=(lo+hi)*0.5
		if nodes>=MAX_NODES:return {"status":"UNRESOLVED","lower_s":minf(earliest,lo),"upper_s":duration,"nodes":nodes}
		nodes+=1
		var cutoff:float=speed*(hi-lo)*0.5+SPACE_EPS
		var g:float=sample_fast(aa,bb,o,vel,ac,av,bv,mid,cutoff if optimize_cutoff else INF,optimize_lazy and optimize_cutoff) if optimize_sample else sample(aa,bb,o,vel,ac,av,bv,mid)
		if not is_finite(g):return {"status":"UNRESOLVED","lower_s":minf(earliest,lo),"upper_s":duration,"nodes":nodes}
		# Fix the midpoint separating axis: the maximum motion of both
		# supports along that axis is bounded by speed * half interval.
		if g>cutoff:continue
		if hi-lo<=TIME_EPS:
			earliest=minf(earliest,lo)
			for t in [lo,mid,hi]:
				var witness:float=(g if t==mid else sample_fast(aa,bb,o,vel,ac,av,bv,t)) if optimize_sample else sample(aa,bb,o,vel,ac,av,bv,t)
				if is_finite(witness) and witness<=0.0:
					return {"status":"CONTACT_BRACKET","lower_s":earliest,"upper_s":t,"witness_gap":witness,"nodes":nodes}
			continue
		stack.append([mid,hi]);stack.append([lo,mid])
	if is_finite(earliest):return {"status":"UNRESOLVED","lower_s":earliest,"upper_s":duration,"nodes":nodes}
	return {"status":"NO_CONTACT","lower_s":duration,"upper_s":duration,"nodes":nodes}

## Preserve all three finite vertices, including zero-area or ill-conditioned
## faces. Never convert a failed ordinary SAT test into a contact witness.
static func finite_vertices(t:PackedVector3Array)->Array:
	if t.size()!=3:return []
	var out:Array=[]
	for p in t:
		if not p.is_finite():return []
		out.append(vec(p))
	return out

## Projection gaps on arbitrary unit axes are valid lower bounds on
## separation even for points, segments or nearly degenerate triangles.
## This axis set is intentionally NOT claimed complete for intersection.
static func degenerate_gap(a:Array,b:Array)->float:
	var origin:Array=a[0];var aa:Array=[];var bb:Array=[]
	for p in a:aa.append(sub(p,origin))
	for p in b:bb.append(sub(p,origin))
	var axes:Array=[[1.0,0.0,0.0],[0.0,1.0,0.0],[0.0,0.0,1.0]]
	var ea:Array=[];var eb:Array=[]
	for i in range(3):
		var x:Array=sub(aa[(i+1)%3],aa[i]);var y:Array=sub(bb[(i+1)%3],bb[i])
		ea.append(x);eb.append(y)
	var na:Array=cross(ea[0],ea[1]);var nb:Array=cross(eb[0],eb[1])
	axes.append(na);axes.append(nb)
	for x in ea:
		axes.append(cross(na,x))
		for y in eb:axes.append(cross(x,y))
	for y in eb:axes.append(cross(nb,y))
	for p in aa:
		for q in bb:
			var d:Array=sub(q,p)
			axes.append(d)
			for x in ea:
				var u:Array=unit(x)
				if not u.is_empty():axes.append(sub(d,mul(u,dot(d,u))))
			for y in eb:
				var u:Array=unit(y)
				if not u.is_empty():axes.append(sub(d,mul(u,dot(d,u))))
	var g:float=-INF
	for raw in axes:
		var n:Array=unit(raw)
		if n.is_empty():continue
		var ia:Array=project(aa,n);var ib:Array=project(bb,n)
		g=maxf(g,maxf(ib[0]-ia[1],ia[0]-ib[1]))
	return g

static func degenerate_sample(a:Array,b:Array,o:Array,v:Array,acc:Array,wa:Array,wb:Array,t:float)->float:
	var aa:Array=[];var bb:Array=[]
	var offset:Array=add(o,mul(add(v,mul(acc,0.5*t)),t))
	for p in a:aa.append(rotate(p,wa,t))
	for p in b:bb.append(add(rotate(p,wb,t),offset))
	return degenerate_gap(aa,bb)

## Certify separation only. If any interval cannot be excluded, return
## UNRESOLVED, never NO_CONTACT based on a missing witness.
static func sweep_degenerate(a:PackedVector3Array,b:PackedVector3Array,offset:Vector3,v:Vector3,acc:Vector3,wa:Vector3,wb:Vector3,duration:float,begin_s:float=0.0)->Dictionary:
	if not offset.is_finite() or not v.is_finite() or not acc.is_finite() or not wa.is_finite() or not wb.is_finite() or not is_finite(duration) or duration<0.0 or duration>2.0 or not is_finite(begin_s) or begin_s<0.0 or begin_s>duration:return {"status":"INVALID"}
	var aa:Array=finite_vertices(a);var bb:Array=finite_vertices(b)
	if aa.is_empty() or bb.is_empty():return {"status":"DEGENERATE_OR_INVALID"}
	var o:Array=vec(offset);var vel:Array=vec(v);var ac:Array=vec(acc);var av:Array=vec(wa);var bv:Array=vec(wb)
	var ra:float=radius(aa);var rb:float=radius(bb)
	var speed:float=maxf(norm(vel),norm(add(vel,mul(ac,duration))))+norm(av)*ra+norm(bv)*rb
	var scale:float=ra+rb+norm(o)+speed*duration
	if not is_finite(scale) or scale>10000.0 or maxf(norm(av),norm(bv))*duration>10000.0:return {"status":"INVALID"}
	var stack:Array=[[begin_s,duration]];var nodes:int=0
	while not stack.is_empty():
		var interval:Array=stack.pop_back();var lo:float=interval[0];var hi:float=interval[1]
		if nodes>=MAX_NODES:return {"status":"UNRESOLVED","lower_s":lo,"upper_s":duration,"nodes":nodes}
		nodes+=1
		var mid:float=(lo+hi)*0.5
		var g:float=degenerate_sample(aa,bb,o,vel,ac,av,bv,mid)
		if is_finite(g) and g>speed*(hi-lo)*0.5+SPACE_EPS:continue
		if not is_finite(g) or hi-lo<=TIME_EPS or speed==0.0:return {"status":"UNRESOLVED","lower_s":lo,"upper_s":duration,"nodes":nodes}
		stack.append([mid,hi]);stack.append([lo,mid])
	return {"status":"NO_CONTACT","lower_s":duration,"upper_s":duration,"nodes":nodes}

## Secondary restricted numerical separation path. Keep legacy sweep
## unchanged; callers may compare both results before using refinement.
static func refine_unresolved(legacy:Dictionary,a:PackedVector3Array,b:PackedVector3Array,offset:Vector3,v:Vector3,acc:Vector3,wa:Vector3,wb:Vector3,duration:float)->Dictionary:
	if legacy.get("status","")!="UNRESOLVED":return legacy.duplicate()
	var refined:Dictionary=Refine.separate(a,b,offset,v,acc,wa,wb,duration)
	if refined.status!="NO_CONTACT":
		var out:Dictionary=legacy.duplicate()
		out["refinement_nodes"]=refined.nodes
		return out
	refined["legacy_status"]="UNRESOLVED"
	refined["legacy_lower_s"]=legacy.lower_s
	refined["legacy_nodes"]=legacy.nodes
	return refined
