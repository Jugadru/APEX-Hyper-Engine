extends RefCounted
## Restricted numerical separation refinement. No intersection witness.
## Double scalar arithmetic; independent rational audit remains authoritative.
const MAX_NODES:int=4096
const MIN_STEP:float=1e-14
static func vec(v:Vector3)->Array:return [float(v.x),float(v.y),float(v.z)]
static func sub(a:Array,b:Array)->Array:return [a[0]-b[0],a[1]-b[1],a[2]-b[2]]
static func dot(a:Array,b:Array)->float:return a[0]*b[0]+a[1]*b[1]+a[2]*b[2]
static func cross(a:Array,b:Array)->Array:return [a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]]
static func l1(a:Array)->float:return absf(a[0])+absf(a[1])+absf(a[2])
static func points(t:PackedVector3Array)->Array:
	if t.size()!=3:return []
	var result:Array=[]
	for p in t:
		if not p.is_finite():return []
		result.append(vec(p))
	return result
static func pose(t:Array,w:float,time:float,o:Array,v:Array)->Array:
	var c:float=cos(w*time);var s:float=sin(w*time)
	var result:Array=[]
	for p in t:result.append([c*p[0]+s*p[2]+o[0]+v[0]*time,p[1]+o[1]+v[1]*time,-s*p[0]+c*p[2]+o[2]+v[2]*time])
	return result
static func margin(a:Array,b:Array,v:Array,spin:float,half:float,guard:float)->float:
	var ea:Array=[];var eb:Array=[]
	for i in range(3):
		ea.append(sub(a[(i+1)%3],a[i]));eb.append(sub(b[(i+1)%3],b[i]))
	var na:Array=cross(ea[0],ea[1]);var nb:Array=cross(eb[0],eb[1])
	var axes:Array=[na,nb,[1.0,0.0,0.0],[0.0,1.0,0.0],[0.0,0.0,1.0]]
	for x in ea:
		axes.append(cross(na,x))
		for y in eb:axes.append(cross(x,y))
	for y in eb:axes.append(cross(nb,y))
	var best:float=-INF
	for raw in axes:
		var scale:float=l1(raw)
		if scale<=1e-20 or not is_finite(scale):continue
		var n:Array=[raw[0]/scale,raw[1]/scale,raw[2]/scale]
		var al:float=INF;var ah:float=-INF;var bl:float=INF;var bh:float=-INF
		for p in a:
			var d:float=dot(p,n);al=minf(al,d);ah=maxf(ah,d)
		for p in b:
			var d:float=dot(p,n);bl=minf(bl,d);bh=maxf(bh,d)
		var speed:float=absf(dot(n,v))+(absf(n[0])+absf(n[2]))*spin
		best=maxf(best,maxf(bl-ah,al-bh)-speed*half-guard)
	return best
static func separate(a:PackedVector3Array,b:PackedVector3Array,offset:Vector3,v:Vector3,acc:Vector3,wa:Vector3,wb:Vector3,duration:float,limit:int=MAX_NODES)->Dictionary:
	var out:Dictionary={"status":"UNRESOLVED","nodes":0,"lower_s":0.0,"upper_s":duration}
	if not offset.is_finite() or not v.is_finite() or not acc.is_finite() or not wa.is_finite() or not wb.is_finite() or not is_finite(duration) or duration<0.0 or duration>0.2 or acc!=Vector3.ZERO or wa.x!=0.0 or wa.z!=0.0 or wb.x!=0.0 or wb.z!=0.0 or maxf(absf(wa.y),absf(wb.y))*duration>0.5 or limit<1 or limit>MAX_NODES:return out
	var aa:Array=points(a);var bb:Array=points(b)
	if aa.is_empty() or bb.is_empty():return out
	var ra:float=0.0;var rb:float=0.0;var scale:float=1.0
	for p in aa:
		ra=maxf(ra,absf(p[0])+absf(p[2]));scale=maxf(scale,l1(p))
	for p in bb:
		rb=maxf(rb,absf(p[0])+absf(p[2]));scale=maxf(scale,l1(p))
	var o:Array=vec(offset);var vel:Array=vec(v)
	var spin:float=absf(wa.y)*ra+absf(wb.y)*rb
	scale+=l1(o)+(l1(vel)+spin)*duration
	if not is_finite(scale) or scale>100.0:return out
	# Separate numerical guard for restricted double arithmetic. This is
	# not a formal rounding proof and does not change legacy SPACE_EPS.
	var guard:float=1e-12*scale
	var zero:Array=[0.0,0.0,0.0];var stack:Array=[[0.0,duration]]
	var min_margin:float=INF;var leaves:int=0;var nodes:int=0
	while not stack.is_empty():
		if nodes>=limit:out.nodes=nodes;return out
		var interval:Array=stack.pop_back();var lo:float=interval[0];var hi:float=interval[1];var mid:float=(lo+hi)*0.5
		nodes+=1
		var gap:float=margin(pose(aa,wa.y,mid,zero,zero),pose(bb,wb.y,mid,o,vel),vel,spin,(hi-lo)*0.5,guard)
		if is_finite(gap) and gap>0.0:
			leaves+=1;min_margin=minf(min_margin,gap);continue
		if not is_finite(gap) or hi-lo<=MIN_STEP or mid<=lo or mid>=hi:out.nodes=nodes;return out
		stack.append([mid,hi]);stack.append([lo,mid])
	return {"status":"NO_CONTACT","nodes":nodes,"leaves":leaves,"margin":min_margin,"lower_s":duration,"upper_s":duration}
