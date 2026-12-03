extends RefCounted
## E-V2C3C2B2B: fixed component geometry rotating about body pivots.
## Each pair has a conservative earliest possible time from initial
## AABB gap and maximum relative support speed. Only pairs unable
## to precede the best witnessed contact may be skipped.
## No response, shape deformation, sporting mutation or 3D claim.
const C=preload("res://experimental/hyper2/contact_compound_sweep_30651.gd")
const R=preload("res://experimental/hyper2/contact_rotating_sweep_30651.gd")
const GUARD:float=0.00000001
const TIME_GUARD:float=0.000002

static func bounds(poly:PackedVector2Array)->Array:
	var x0:float=INF;var x1:float=-INF;var y0:float=INF;var y1:float=-INF
	for p in poly:
		x0=minf(x0,float(p.x));x1=maxf(x1,float(p.x))
		y0=minf(y0,float(p.y));y1=maxf(y1,float(p.y))
	return [x0,x1,y0,y1]

## Optional static vertical intervals extrude each planar convex hull
## into a conservative 3D prism. Yaw preserves these intervals.
## No pitch, roll, heave or exact triangle contact is inferred.
static func height_intervals(parts:Array)->Dictionary:
	var out:Dictionary={}
	for part in parts:
		if not part is Dictionary or not part.has("min_y") or not part.has("max_y"):return {}
		if not typeof(part.min_y) in [TYPE_FLOAT,TYPE_INT] or not typeof(part.max_y) in [TYPE_FLOAT,TYPE_INT]:return {}
		var lo:float=part.min_y;var hi:float=part.max_y
		if not is_finite(lo) or not is_finite(hi) or hi<lo:return {}
		out[part.id]=[lo,hi]
	return out

static func sweep(a:Array,b:Array,offset:Vector2,v:Vector2,acc:Vector2,wa:float,wb:float,duration:float,prisms:bool=false)->Dictionary:
	if not offset.is_finite() or not v.is_finite() or not acc.is_finite() or not is_finite(wa) or not is_finite(wb) or not is_finite(duration) or duration<0.0 or duration>2.0:return {"status":"INVALID"}
	var pa:Array=C.prepare(a);var pb:Array=C.prepare(b)
	if pa.is_empty() or pb.is_empty():return {"status":"INVALID"}
	var heights_a:Dictionary={};var heights_b:Dictionary={}
	if prisms:
		heights_a=height_intervals(a);heights_b=height_intervals(b)
		if heights_a.size()!=pa.size() or heights_b.size()!=pb.size():return {"status":"INVALID"}
	var vertical_culled:int=0
	var vx:float=float(v.x)+float(acc.x)*duration
	var vy:float=float(v.y)+float(acc.y)*duration
	var linear:float=maxf(sqrt(float(v.x)*float(v.x)+float(v.y)*float(v.y)),sqrt(vx*vx+vy*vy))
	for part in pa:
		part["bounds"]=bounds(part.poly);part["radius"]=R.radius(part.poly)
	for part in pb:
		part["bounds"]=bounds(part.poly);part["radius"]=R.radius(part.poly)
	var candidates:Array=[];var culled:int=0
	for left in pa:
		var aa:Array=left.bounds
		for right in pb:
			var vertical_gap:float=-INF
			if prisms:
				var ya:Array=heights_a[left.id];var yb:Array=heights_b[right.id]
				vertical_gap=maxf(float(yb[0])-float(ya[1]),float(ya[0])-float(yb[1]))
				if vertical_gap>GUARD:
					vertical_culled+=1;culled+=1;continue
			var bb:Array=right.bounds
			var gap:float=maxf(0.0,maxf(maxf(float(bb[0])+float(offset.x)-float(aa[1]),float(aa[0])-float(bb[1])-float(offset.x)),maxf(float(bb[2])+float(offset.y)-float(aa[3]),float(aa[2])-float(bb[3])-float(offset.y))))
			var speed:float=linear+absf(wa)*float(left.radius)+absf(wb)*float(right.radius)
			if not is_finite(speed):return {"status":"INVALID"}
			var lower:float=maxf(0.0,gap-GUARD)/speed if speed>0.0 else (INF if gap>GUARD else 0.0)
			if lower>duration:
				culled+=1;continue
			candidates.append({"a":left,"b":right,"lower":lower,"vertical_gap":vertical_gap})
	candidates.sort_custom(func(x:Dictionary,y:Dictionary)->bool:
		if float(x.lower)!=float(y.lower):return float(x.lower)<float(y.lower)
		if int(x.a.id)!=int(y.a.id):return int(x.a.id)<int(y.a.id)
		return int(x.b.id)<int(y.b.id))
	var best:float=INF;var uncertain:float=INF;var found:Array=[]
	var checked:int=0;var nodes:int=0
	for pair in candidates:
		if float(pair.lower)>best+TIME_GUARD:
			culled+=1;continue
		var horizon:float=minf(duration,best+TIME_GUARD)
		var h:Dictionary=R.sweep(pair.a.poly,pair.b.poly,offset,v,acc,wa,wb,horizon)
		checked+=1;nodes+=int(h.get("nodes",0))
		if h.status=="INVALID":return {"status":"INVALID"}
		if h.status=="NO_CONTACT":continue
		if h.status=="UNRESOLVED" or (prisms and float(pair.vertical_gap)>0.0):
			uncertain=minf(uncertain,maxf(float(pair.lower),float(h.lower_s)))
			continue
		if not h.status in ["CONTACT_BRACKET","INITIAL_OVERLAP"]:return {"status":"INVALID"}
		h["a_id"]=pair.a.id;h["b_id"]=pair.b.id
		if prisms:
			h["vertical_gap"]=pair.vertical_gap
			if h.status=="INITIAL_OVERLAP" and float(pair.vertical_gap)>=-GUARD:h.status="CONTACT_BRACKET"
		h["lower_s"]=maxf(float(pair.lower),float(h.lower_s))
		if float(h.lower_s)>float(h.upper_s):return {"status":"INVALID"}
		found.append(h);best=minf(best,float(h.upper_s))
	if uncertain<=minf(best,duration):
		return {"status":"UNRESOLVED","lower_s":uncertain,"upper_s":minf(best,duration),"checked":checked,"culled":culled,"vertical_culled":vertical_culled,"nodes":nodes,"hits":[]}
	if found.is_empty():
		return {"status":"NO_CONTACT","lower_s":duration,"upper_s":duration,"checked":checked,"culled":culled,"vertical_culled":vertical_culled,"nodes":nodes,"hits":[]}
	var hits:Array=[];var lower:float=best;var penetrating:bool=false
	# These are possible earliest component pairs, not a claim that
	# their exact impact instants are identical within the brackets.
	for h in found:
		if float(h.lower_s)<=best:
			hits.append(h);lower=minf(lower,float(h.lower_s))
			penetrating=penetrating or h.status=="INITIAL_OVERLAP"
	hits.sort_custom(func(x:Dictionary,y:Dictionary)->bool:
		return int(x.a_id)<int(y.a_id) if int(x.a_id)!=int(y.a_id) else int(x.b_id)<int(y.b_id))
	return {"status":"INITIAL_OVERLAP" if penetrating else "CONTACT_BRACKET","lower_s":lower,"upper_s":best,"hits":hits,"checked":checked,"culled":culled,"vertical_culled":vertical_culled,"nodes":nodes}
