extends RefCounted
## E-V2C3C2B2A: isolated rotating convex projected shapes.
## Local polygons about fixed body pivots, constant angular rates,
## relative accelerated translation. Binary64 scalar geometry.
## A sampled intersection gives an upper time bound; a conservative
## interval exclusion gives a lower bound. Never infer NO_CONTACT
## from sampling alone. Unresolved intervals fail closed.
const S=preload("res://experimental/hyper2/contact_rigid_sweep_30651.gd")
const TIME_EPS:float=0.0000001
const SPACE_EPS:float=0.00000001
const MAX_NODES:int=65536

static func radius(poly:PackedVector2Array)->float:
	var result:float=0.0
	for p in poly:
		result=maxf(result,sqrt(float(p.x)*float(p.x)+float(p.y)*float(p.y)))
	return result

static func transform(poly:PackedVector2Array,angle:float,x:float,y:float)->Array:
	var result:Array=[]
	var c:float=cos(angle);var s:float=sin(angle)
	for p in poly:
		result.append([x+c*float(p.x)-s*float(p.y),y+s*float(p.x)+c*float(p.y)])
	return result

static func gap(a:Array,b:Array)->float:
	var maximum:float=-INF
	for poly in [a,b]:
		for i in range(poly.size()):
			var p:Array=poly[i];var q:Array=poly[(i+1)%poly.size()]
			var dx:float=q[0]-p[0];var dy:float=q[1]-p[1]
			var length:float=sqrt(dx*dx+dy*dy)
			var nx:float=-dy/length;var ny:float=dx/length
			var al:float=INF;var ah:float=-INF;var bl:float=INF;var bh:float=-INF
			for v in a:
				var d:float=v[0]*nx+v[1]*ny
				al=minf(al,d);ah=maxf(ah,d)
			for v in b:
				var d:float=v[0]*nx+v[1]*ny
				bl=minf(bl,d);bh=maxf(bh,d)
			maximum=maxf(maximum,maxf(bl-ah,al-bh))
	return maximum

static func sample(a:PackedVector2Array,b:PackedVector2Array,offset:Vector2,v:Vector2,acc:Vector2,wa:float,wb:float,t:float)->float:
	var x:float=float(offset.x)+(float(v.x)+0.5*float(acc.x)*t)*t
	var y:float=float(offset.y)+(float(v.y)+0.5*float(acc.y)*t)*t
	return gap(transform(a,wa*t,0.0,0.0),transform(b,wb*t,x,y))

static func sweep(a:PackedVector2Array,b:PackedVector2Array,offset:Vector2,v:Vector2,acc:Vector2,wa:float,wb:float,duration:float)->Dictionary:
	if not S.convex(a) or not S.convex(b) or not offset.is_finite() or not v.is_finite() or not acc.is_finite() or not is_finite(wa) or not is_finite(wb) or not is_finite(duration) or duration<0.0 or duration>2.0:return {"status":"INVALID"}
	var first:float=sample(a,b,offset,v,acc,wa,wb,0.0)
	if first<=0.0:return {"status":"INITIAL_OVERLAP" if first< -SPACE_EPS else "CONTACT_BRACKET","lower_s":0.0,"upper_s":0.0,"witness_gap":first,"nodes":1}
	# The norm of linear relative velocity is convex in time, so
	# its maximum is bounded by endpoint norms. Rotation moves
	# every point at speed <= angular rate * pivot radius.
	var vx:float=float(v.x)+float(acc.x)*duration
	var vy:float=float(v.y)+float(acc.y)*duration
	var speed:float=maxf(sqrt(float(v.x)*float(v.x)+float(v.y)*float(v.y)),sqrt(vx*vx+vy*vy))+absf(wa)*radius(a)+absf(wb)*radius(b)
	if not is_finite(speed):return {"status":"INVALID"}
	var stack:Array=[[0.0,duration]]
	var uncertain:float=INF;var nodes:int=0
	while not stack.is_empty():
		if nodes>=MAX_NODES:return {"status":"UNRESOLVED","lower_s":0.0 if not is_finite(uncertain) else uncertain,"upper_s":duration,"nodes":nodes}
		var interval:Array=stack.pop_back()
		var lo:float=interval[0];var hi:float=interval[1];var mid:float=(lo+hi)*0.5
		nodes+=1
		var g:float=sample(a,b,offset,v,acc,wa,wb,mid)
		if not is_finite(g):return {"status":"UNRESOLVED","lower_s":lo,"upper_s":duration,"nodes":nodes}
		# The separating axis at the midpoint remains a separating
		# axis for the interval if its gap exceeds total possible
		# support movement on that FIXED axis (plus numerical guard).
		if g>speed*(hi-lo)*0.5+SPACE_EPS:continue
		if hi-lo<=TIME_EPS:
			uncertain=minf(uncertain,lo)
			for t in [lo,mid,hi]:
				var witness:float=sample(a,b,offset,v,acc,wa,wb,t)
				if witness<=0.0:
					return {"status":"CONTACT_BRACKET","lower_s":uncertain,"upper_s":t,"witness_gap":witness,"nodes":nodes}
			continue
		# Process earlier intervals first. All excluded intervals
		# before the first uncertain leaf have been certified clear.
		stack.append([mid,hi]);stack.append([lo,mid])
	if is_finite(uncertain):return {"status":"UNRESOLVED","lower_s":uncertain,"upper_s":duration,"nodes":nodes}
	return {"status":"NO_CONTACT","lower_s":duration,"upper_s":duration,"nodes":nodes}
