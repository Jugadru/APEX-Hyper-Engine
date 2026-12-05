extends RefCounted
## B3B2B1: conservative swept triangle AABB hierarchy.
## Broad phase only; candidate pairs are NOT contacts.
## Stable triangle IDs are input indices. No triangle simplification.
const R=preload("res://experimental/hyper2/contact_triangle_angular_30651.gd")
const GUARD:float=0.0000001
const MAX_TRIANGLES:int=100000
const MAX_VISITS:int=2000000

static func union_box(a:Array,b:Array)->Array:
	var out:Array=[]
	for i in range(3):out.append(minf(a[i],b[i]))
	for i in range(3,6):out.append(maxf(a[i],b[i]))
	return out

static func overlaps(a:Array,b:Array)->bool:
	for i in range(3):
		if float(a[i])-float(b[i+3])>GUARD or float(b[i])-float(a[i+3])>GUARD:return false
	return true

static func prepare_mesh(mesh:Array,allow_degenerate:bool=false)->Dictionary:
	if mesh.is_empty() or mesh.size()>MAX_TRIANGLES:return {}
	var points:Array=[]
	var radius:float=0.0
	for tri in mesh:
		if not tri is PackedVector3Array:return {}
		var p:Array=R.finite_vertices(tri) if allow_degenerate else R.prepare(tri)
		if p.is_empty():return {}
		points.append(p)
		radius=maxf(radius,R.radius(p))
	return {"points":points,"radius":radius}

## Each vertex is enclosed at the midpoint plus a displacement
## bound over the entire interval. Rotation speed <= |w|*radius.
## Translation per-axis derivative is affine; endpoint maxima suffice.
static func swept_boxes(points:Array,o:Array,v:Array,acc:Array,w:Array,duration:float)->Array:
	var mid:float=duration*0.5
	var center:Array=R.add(o,R.mul(R.add(v,R.mul(acc,0.5*mid)),mid))
	var end_v:Array=R.add(v,R.mul(acc,duration))
	var rate:float=R.norm(w)
	var boxes:Array=[]
	for tri in points:
		var rotation_pad:float=R.radius(tri)*rate*mid
		var box:Array=[INF,INF,INF,-INF,-INF,-INF]
		for p in tri:
			var q:Array=R.add(R.rotate(p,w,mid),center)
			for i in range(3):
				box[i]=minf(box[i],q[i])
				box[i+3]=maxf(box[i+3],q[i])
		for i in range(3):
			var pad:float=rotation_pad+maxf(absf(v[i]),absf(end_v[i]))*mid+GUARD
			box[i]-=pad
			box[i+3]+=pad
		boxes.append(box)
	return boxes

## Specialization for finite, validated local triangles at t=0.
## Same GUARD and min/max order as swept_boxes with zero motion.
static func static_boxes(points:Array)->Array:
	var boxes:Array=[]
	for tri in points:
		var p:Array=tri[0];var q:Array=tri[1];var r:Array=tri[2]
		var box:Array=[]
		for i in range(3):box.append(minf(minf(float(p[i])+0.0,float(q[i])+0.0),float(r[i])+0.0)-GUARD)
		for i in range(3):box.append(maxf(maxf(float(p[i])+0.0,float(q[i])+0.0),float(r[i])+0.0)+GUARD)
		boxes.append(box)
	return boxes

static func build(boxes:Array,ids:Array,leaf_size:int)->Dictionary:
	var box:Array=boxes[ids[0]].duplicate()
	for id in ids:box=union_box(box,boxes[id])
	var node:Dictionary={"box":box,"count":ids.size()}
	if ids.size()<=leaf_size:
		node["ids"]=ids
		return node
	var axis:int=0
	for i in range(1,3):
		if float(box[i+3])-float(box[i])>float(box[axis+3])-float(box[axis]):axis=i
	ids.sort_custom(func(a:int,b:int)->bool:
		var ca:float=float(boxes[a][axis])+float(boxes[a][axis+3])
		var cb:float=float(boxes[b][axis])+float(boxes[b][axis+3])
		return a<b if ca==cb else ca<cb)
	var middle:int=ids.size()/2
	node["left"]=build(boxes,ids.slice(0,middle),leaf_size)
	node["right"]=build(boxes,ids.slice(middle),leaf_size)
	return node

## Reuse only the partition of stable triangle IDs. Every bound is
## recomputed from the current swept boxes, never from a previous pose.
## Verify that each input ID appears exactly once, including degenerate faces.
static func refit_node(topology:Dictionary,boxes:Array,seen:PackedByteArray,leaf_size:int,depth:int=0)->Dictionary:
	if depth>32 or not topology.has("count"):return {}
	if topology.has("ids"):
		if topology.has("left") or topology.has("right") or not topology.ids is Array:return {}
		var ids:Array=topology.ids
		if ids.is_empty() or ids.size()>leaf_size or int(topology.count)!=ids.size():return {}
		var box:Array=[]
		for id in ids:
			if not id is int or id<0 or id>=boxes.size() or seen[id]!=0:return {}
			seen[id]=1
			box=boxes[id].duplicate() if box.is_empty() else union_box(box,boxes[id])
		return {"box":box,"count":ids.size(),"ids":ids.duplicate()}
	if not topology.has("left") or not topology.has("right") or not topology.left is Dictionary or not topology.right is Dictionary:return {}
	var left:Dictionary=refit_node(topology.left,boxes,seen,leaf_size,depth+1)
	if left.is_empty():return {}
	var right:Dictionary=refit_node(topology.right,boxes,seen,leaf_size,depth+1)
	if right.is_empty():return {}
	var count:int=int(left.count)+int(right.count)
	if count!=int(topology.count):return {}
	return {"box":union_box(left.box,right.box),"count":count,"left":left,"right":right}

static func refit(topology:Dictionary,boxes:Array,leaf_size:int)->Dictionary:
	var seen:=PackedByteArray()
	seen.resize(boxes.size())
	var root:Dictionary=refit_node(topology,boxes,seen,leaf_size)
	if root.is_empty() or int(root.count)!=boxes.size():return {}
	for flag in seen:
		if flag!=1:return {}
	return root

static func candidates(a:Array,b:Array,offset:Vector3,v:Vector3,acc:Vector3,wa:Vector3,wb:Vector3,duration:float,leaf_size:int=4,pair_limit:int=100000,allow_degenerate:bool=false,topologies:Array=[],compare_rebuild:bool=false)->Dictionary:
	if not offset.is_finite() or not v.is_finite() or not acc.is_finite() or not wa.is_finite() or not wb.is_finite() or not is_finite(duration) or duration<0.0 or duration>2.0 or leaf_size<1 or leaf_size>32 or pair_limit<1 or pair_limit>1000000:return {"status":"INVALID"}
	var pa:Dictionary=prepare_mesh(a,allow_degenerate);var pb:Dictionary=prepare_mesh(b,allow_degenerate)
	if pa.is_empty() or pb.is_empty():return {"status":"DEGENERATE_OR_INVALID"}
	var zero:Array=[0.0,0.0,0.0]
	var o:Array=R.vec(offset);var vel:Array=R.vec(v);var ac:Array=R.vec(acc);var av:Array=R.vec(wa);var bv:Array=R.vec(wb)
	var speed:float=maxf(R.norm(vel),R.norm(R.add(vel,R.mul(ac,duration))))+R.norm(av)*float(pa.radius)+R.norm(bv)*float(pb.radius)
	var scale:float=float(pa.radius)+float(pb.radius)+R.norm(o)+speed*duration
	if not is_finite(scale) or scale>10000.0 or maxf(R.norm(av),R.norm(bv))*duration>10000.0:return {"status":"INVALID"}
	var start:int=Time.get_ticks_usec()
	var aa:Array=swept_boxes(pa.points,zero,zero,zero,av,duration)
	var bb:Array=swept_boxes(pb.points,o,vel,ac,bv,duration)
	var box_us:int=Time.get_ticks_usec()-start
	var root_a:Dictionary;var root_b:Dictionary
	var reused:bool=not topologies.is_empty()
	var reference_a:Dictionary={};var reference_b:Dictionary={}
	var tree_start:int=Time.get_ticks_usec()
	if reused:
		if topologies.size()!=2 or not topologies[0] is Dictionary or not topologies[1] is Dictionary:return {"status":"INVALID_TOPOLOGY"}
		root_a=refit(topologies[0],aa,leaf_size);root_b=refit(topologies[1],bb,leaf_size)
		if root_a.is_empty() or root_b.is_empty():return {"status":"INVALID_TOPOLOGY"}
	else:
		root_a=build(aa,all_ids(aa.size()),leaf_size)
		root_b=build(bb,all_ids(bb.size()),leaf_size)
	var tree_us:int=Time.get_ticks_usec()-tree_start
	var query_start:int=Time.get_ticks_usec()
	var result:Dictionary=traverse(aa,bb,root_a,root_b,pair_limit)
	var query_us:int=Time.get_ticks_usec()-query_start
	if result.status!="COMPLETE":return result
	var reference_tree_us:int=0;var reference_query_us:int=0
	var matched:bool=false
	if reused and compare_rebuild:
		var reference_start:int=Time.get_ticks_usec()
		reference_a=build(aa,all_ids(aa.size()),leaf_size)
		reference_b=build(bb,all_ids(bb.size()),leaf_size)
		reference_tree_us=Time.get_ticks_usec()-reference_start
		reference_start=Time.get_ticks_usec()
		var reference:Dictionary=traverse(aa,bb,reference_a,reference_b,pair_limit)
		reference_query_us=Time.get_ticks_usec()-reference_start
		matched=reference.status=="COMPLETE" and result.pairs==reference.get("pairs",[]) and result.total==reference.get("total",-1) and result.culled==reference.get("culled",-1)
		if not matched:return {"status":"REFIT_MISMATCH"}
	result["build_us"]=box_us+tree_us
	result["box_us"]=box_us;result["tree_us"]=tree_us;result["query_us"]=query_us
	result["reused"]=reused;result["matched"]=matched
	result["reference_tree_us"]=reference_tree_us;result["reference_query_us"]=reference_query_us
	result["topologies"]=[root_a,root_b]
	return result

static func all_ids(count:int)->Array:
	var ids:Array=[]
	for i in range(count):ids.append(i)
	return ids

static func traverse(aa:Array,bb:Array,root_a:Dictionary,root_b:Dictionary,pair_limit:int)->Dictionary:
	var stack:Array=[[root_a,root_b]]
	var pairs:Array[Vector2i]=[]
	var culled:int=0;var checked:int=0;var visits:int=0
	while not stack.is_empty():
		if visits>=MAX_VISITS:return {"status":"BUDGET_EXCEEDED","node_visits":visits}
		var pair:Array=stack.pop_back()
		var left:Dictionary=pair[0];var right:Dictionary=pair[1]
		visits+=1
		if not overlaps(left.box,right.box):
			culled+=int(left.count)*int(right.count)
			continue
		var la:bool=left.has("ids");var lb:bool=right.has("ids")
		if la and lb:
			for i in left.ids:
				for j in right.ids:
					checked+=1
					if not overlaps(aa[i],bb[j]):
						culled+=1
						continue
					if pairs.size()>=pair_limit:return {"status":"BUDGET_EXCEEDED","node_visits":visits}
					pairs.append(Vector2i(i,j))
		elif not la and (lb or int(left.count)>=int(right.count)):
			stack.append([left.right,right]);stack.append([left.left,right])
		else:
			stack.append([left,right.right]);stack.append([left,right.left])
	pairs.sort_custom(func(x:Vector2i,y:Vector2i)->bool:return x.x<y.x if x.x!=y.x else x.y<y.y)
	var total:int=aa.size()*bb.size()
	if culled+pairs.size()!=total:return {"status":"ACCOUNTING_ERROR"}
	return {"status":"COMPLETE","pairs":pairs,"total":total,"culled":culled,"leaf_checks":checked,"node_visits":visits}

## First contact across the entire requested time horizon. A static local
## AABB supplies a radius upper bound; per-axis initial gap divided by
## max relative point speed supplies a conservative lower time bound.
## Bounds are numerical with guard, not interval-arithmetic certificates.
const MAX_TEMPORAL_QUEUE:int=250000
const FIRST_BRACKET_LIMIT:float=0.000002

static func box_radius(box:Array)->float:
	var squared:float=0.0
	for i in range(3):
		var extent:float=maxf(absf(box[i]),absf(box[i+3]))
		squared+=extent*extent
	return sqrt(squared)

## Bound both directed support gaps on each axis throughout the horizon.
## |(w cross r)_i| <= |e_i cross w| * radius, so pure yaw has
## exactly zero vertical angular speed. Signed translation endpoints
## bound the derivative for constant acceleration. A negative closing
## speed also bounds the latest possible overlap, not just the earliest.
static func axis_angular(w:Array)->Array:
	return [sqrt(w[1]*w[1]+w[2]*w[2]),sqrt(w[0]*w[0]+w[2]*w[2]),sqrt(w[0]*w[0]+w[1]*w[1])]

static func lower_bound(a:Array,b:Array,o:Array,vel_lo:Array,vel_hi:Array,angular_a:Array,angular_b:Array,duration:float)->float:
	var ra:float=box_radius(a);var rb:float=box_radius(b)
	var lo:float=0.0;var hi:float=duration
	for i in range(3):
		var extra:float=float(angular_a[i])*ra+float(angular_b[i])*rb
		var gaps:Array=[float(b[i])+float(o[i])-float(a[i+3])-GUARD,float(a[i])-float(b[i+3])-float(o[i])-GUARD]
		var closing:Array=[extra-float(vel_lo[i]),extra+float(vel_hi[i])]
		for j in range(2):
			var g:float=gaps[j];var c:float=closing[j]
			if g>0.0:
				if c<=0.0:return INF
				lo=maxf(lo,g/c-R.TIME_EPS)
			elif c<0.0:
				hi=minf(hi,g/c+R.TIME_EPS)
			if lo>hi:return INF
	return maxf(0.0,lo)

## Same operation order as lower_bound; radii are cached only within
## one immutable-pose search. No approximate geometry or new culling.
static func lower_bound_cached(a:Array,b:Array,o:Array,vel_lo:Array,vel_hi:Array,angular_a:Array,angular_b:Array,duration:float,ra:float,rb:float)->float:
	var lo:float=0.0;var hi:float=duration
	for i in range(3):
		var extra:float=float(angular_a[i])*ra+float(angular_b[i])*rb
		var g:float=float(b[i])+float(o[i])-float(a[i+3])-GUARD
		var c:float=extra-float(vel_lo[i])
		if g>0.0:
			if c<=0.0:return INF
			lo=maxf(lo,g/c-R.TIME_EPS)
		elif c<0.0:hi=minf(hi,g/c+R.TIME_EPS)
		if lo>hi:return INF
		g=float(a[i])-float(b[i+3])-float(o[i])-GUARD
		c=extra+float(vel_hi[i])
		if g>0.0:
			if c<=0.0:return INF
			lo=maxf(lo,g/c-R.TIME_EPS)
		elif c<0.0:hi=minf(hi,g/c+R.TIME_EPS)
		if lo>hi:return INF
	return maxf(0.0,lo)

static func node_radius(node:Dictionary,stats:Array)->float:
	if node.has("temporal_radius"):
		stats[1]+=1
	else:
		node["temporal_radius"]=box_radius(node.box);stats[0]+=1
	return float(node.temporal_radius)

static func leaf_radius(boxes:Array,cache:PackedFloat64Array,id:int,stats:Array)->float:
	if cache[id]<0.0:
		cache[id]=box_radius(boxes[id]);stats[0]+=1
	else:stats[1]+=1
	return cache[id]

static func heap_push(heap:Array,item:Array)->void:
	heap.append(item)
	var i:int=heap.size()-1
	while i>0:
		var p:int=(i-1)/2
		if float(heap[p][0])<=float(item[0]):break
		heap[i]=heap[p];i=p
	heap[i]=item

static func heap_pop(heap:Array)->Array:
	var out:Array=heap[0]
	var last:Array=heap.pop_back()
	if heap.is_empty():return out
	var i:int=0
	while 2*i+1<heap.size():
		var child:int=2*i+1
		if child+1<heap.size() and float(heap[child+1][0])<float(heap[child][0]):child+=1
		if float(last[0])<=float(heap[child][0]):break
		heap[i]=heap[child];i=child
	heap[i]=last
	return out

static func first_contact(a:Array,b:Array,offset:Vector3,v:Vector3,acc:Vector3,wa:Vector3,wb:Vector3,duration:float,leaf_size:int=4,pair_limit:int=100000,allow_degenerate:bool=false,topologies:Array=[],seed_pair:Array=[],activate_refinement:bool=false,optimize_bounds:bool=false,optimize_angular:bool=false,optimize_static:bool=false,optimize_cutoff:bool=false,optimize_lazy:bool=false)->Dictionary:
	if not offset.is_finite() or not v.is_finite() or not acc.is_finite() or not wa.is_finite() or not wb.is_finite() or not is_finite(duration) or duration<0.0 or duration>2.0 or leaf_size<1 or leaf_size>32 or pair_limit<1 or pair_limit>1000000:return {"status":"INVALID"}
	var start:int=Time.get_ticks_usec()
	var pa:Dictionary=prepare_mesh(a,allow_degenerate);var pb:Dictionary=prepare_mesh(b,allow_degenerate)
	var prepare_us:int=Time.get_ticks_usec()-start
	if pa.is_empty() or pb.is_empty():return {"status":"DEGENERATE_OR_INVALID"}
	var o:Array=R.vec(offset);var vel:Array=R.vec(v);var ac:Array=R.vec(acc);var av:Array=R.vec(wa);var bv:Array=R.vec(wb)
	var end_v:Array=R.add(vel,R.mul(ac,duration))
	var angular_a:float=R.norm(av);var angular_b:float=R.norm(bv)
	var speed:float=maxf(R.norm(vel),R.norm(end_v))+angular_a*float(pa.radius)+angular_b*float(pb.radius)
	var scale:float=float(pa.radius)+float(pb.radius)+R.norm(o)+speed*duration
	if not is_finite(scale) or scale>10000.0 or maxf(angular_a,angular_b)*duration>10000.0:return {"status":"INVALID"}
	var vel_lo:Array=[];var vel_hi:Array=[]
	for i in range(3):
		vel_lo.append(minf(vel[i],end_v[i]));vel_hi.append(maxf(vel[i],end_v[i]))
	var axis_a:Array=axis_angular(av);var axis_b:Array=axis_angular(bv)
	var zero:Array=[0.0,0.0,0.0]
	var static_start:int=Time.get_ticks_usec()
	var aa:Array=static_boxes(pa.points) if optimize_static else swept_boxes(pa.points,zero,zero,zero,zero,0.0)
	var bb:Array=static_boxes(pb.points) if optimize_static else swept_boxes(pb.points,zero,zero,zero,zero,0.0)
	var static_us:int=Time.get_ticks_usec()-static_start
	var tree_start:int=Time.get_ticks_usec()
	var root_a:Dictionary;var root_b:Dictionary
	if topologies.is_empty():
		root_a=build(aa,all_ids(aa.size()),leaf_size);root_b=build(bb,all_ids(bb.size()),leaf_size)
	else:
		if topologies.size()!=2 or not topologies[0] is Dictionary or not topologies[1] is Dictionary:return {"status":"INVALID_TOPOLOGY"}
		root_a=refit(topologies[0],aa,leaf_size);root_b=refit(topologies[1],bb,leaf_size)
		if root_a.is_empty() or root_b.is_empty():return {"status":"INVALID_TOPOLOGY"}
	var tree_us:int=Time.get_ticks_usec()-tree_start
	var build_us:int=Time.get_ticks_usec()-start
	var total:int=a.size()*b.size();var excluded:int=0;var tested:int=0;var visits:int=0
	var separated:int=0;var uncertain:int=0;var witnesses:int=0;var degenerate_tested:int=0
	var uncertain_pairs:Array=[]
	var refined_separated:int=0;var refinement_nodes:int=0;var legacy_earliest:float=INF
	var best:float=duration;var earliest:float=INF;var witness_id:Vector2i=Vector2i(-1,-1)
	# A seed is only a hint. Recompute a real witness over the original
	# motion; never trust a time from a separately transformed mesh.
	var seed_checks:int=0;var seed_valid:bool=false
	if not seed_pair.is_empty():
		if seed_pair.size()!=2 or not seed_pair[0] is int or not seed_pair[1] is int:return {"status":"INVALID_SEED"}
		var si:int=seed_pair[0];var sj:int=seed_pair[1]
		if si<0 or si>=a.size() or sj<0 or sj>=b.size():return {"status":"INVALID_SEED"}
		if not R.prepare(a[si]).is_empty() and not R.prepare(b[sj]).is_empty():
			seed_checks=1
			var seed:Dictionary=R.sweep(a[si],b[sj],offset,v,acc,wa,wb,duration,0.0,optimize_angular,optimize_cutoff,optimize_lazy)
			if seed.status=="CONTACT_BRACKET":
				best=float(seed.upper_s);earliest=float(seed.lower_s);legacy_earliest=earliest
				witness_id=Vector2i(si,sj);seed_valid=true
	var radius_a:=PackedFloat64Array();var radius_b:=PackedFloat64Array()
	if optimize_bounds:
		radius_a.resize(aa.size());radius_b.resize(bb.size())
		radius_a.fill(-1.0);radius_b.fill(-1.0)
	var radius_stats:Array=[0,0]
	var heap:Array=[]
	var root_bound:float=lower_bound_cached(root_a.box,root_b.box,o,vel_lo,vel_hi,axis_a,axis_b,best,node_radius(root_a,radius_stats),node_radius(root_b,radius_stats)) if optimize_bounds else lower_bound(root_a.box,root_b.box,o,vel_lo,vel_hi,axis_a,axis_b,best)
	heap_push(heap,[root_bound,root_a,root_b,total])
	while not heap.is_empty():
		if visits>=MAX_VISITS or heap.size()>MAX_TEMPORAL_QUEUE:
			return {"status":"BUDGET_EXCEEDED","tested":tested,"node_visits":visits,"excluded":excluded,"total":total,"queue":heap.size(),"seed_checks":seed_checks,"seed_valid":seed_valid,"best_s":best,"separated":separated,"unresolved":uncertain,"witnesses":witnesses}
		var item:Array=heap_pop(heap);var lower:float=item[0];visits+=1
		if lower>best:
			excluded+=int(item[3])
			# Heap order proves every remaining lower bound is also later.
			for pending in heap:excluded+=int(pending[3])
			heap.clear();break
		if item[1] is int:
			if tested+seed_checks>=pair_limit:return {"status":"BUDGET_EXCEEDED","tested":tested,"node_visits":visits,"excluded":excluded,"total":total,"queue":heap.size(),"seed_checks":seed_checks,"seed_valid":seed_valid,"best_s":best,"separated":separated,"unresolved":uncertain,"witnesses":witnesses}
			var i:int=item[1];var j:int=item[2]
			var ta:PackedVector3Array=a[i];var tb:PackedVector3Array=b[j]
			var bad:bool=R.prepare(ta).is_empty() or R.prepare(tb).is_empty()
			if bad:degenerate_tested+=1
			var h:Dictionary=R.sweep_degenerate(ta,tb,offset,v,acc,wa,wb,best,lower) if bad else R.sweep(ta,tb,offset,v,acc,wa,wb,best,lower,optimize_angular,optimize_cutoff,optimize_lazy)
			tested+=1
			match h.status:
				"NO_CONTACT":separated+=1
				"UNRESOLVED":
					legacy_earliest=minf(legacy_earliest,float(h.lower_s))
					var refinement:Dictionary=R.refine_unresolved(h,ta,tb,offset,v,acc,wa,wb,best)
					var applied:bool=activate_refinement and not bad and refinement.status=="NO_CONTACT"
					refinement_nodes+=int(refinement.get("nodes",0)) if refinement.status=="NO_CONTACT" else int(refinement.get("refinement_nodes",0))
					uncertain_pairs.append({"pair":[i,j],"begin_s":lower,"end_s":best,"lower_s":h.lower_s,"upper_s":h.upper_s,"nodes":h.nodes,"degenerate":bad,"refinement":refinement,"applied":applied})
					if applied:
						separated+=1;refined_separated+=1
					else:
						uncertain+=1;earliest=minf(earliest,float(h.lower_s))
				"CONTACT_BRACKET":
					witnesses+=1;earliest=minf(earliest,float(h.lower_s));legacy_earliest=minf(legacy_earliest,float(h.lower_s))
					if witness_id.x<0 or float(h.upper_s)<best:
						best=float(h.upper_s);witness_id=Vector2i(i,j)
				_:return {"status":"NARROW_INVALID","pair":[i,j],"narrow_status":h.status}
			continue
		var left:Dictionary=item[1];var right:Dictionary=item[2]
		var la:bool=left.has("ids");var lb:bool=right.has("ids")
		if la and lb:
			for i in left.ids:
				for j in right.ids:
					var bound:float=maxf(lower,lower_bound_cached(aa[i],bb[j],o,vel_lo,vel_hi,axis_a,axis_b,best,leaf_radius(aa,radius_a,i,radius_stats),leaf_radius(bb,radius_b,j,radius_stats)) if optimize_bounds else lower_bound(aa[i],bb[j],o,vel_lo,vel_hi,axis_a,axis_b,best))
					if bound>best:excluded+=1
					else:heap_push(heap,[bound,i,j,1])
		else:
			var children:Array=[]
			if not la and (lb or int(left.count)>=int(right.count)):
				children=[[left.left,right],[left.right,right]]
			else:children=[[left,right.left],[left,right.right]]
			for child in children:
				var x:Dictionary=child[0];var y:Dictionary=child[1]
				var count:int=int(x.count)*int(y.count)
				var bound:float=maxf(lower,lower_bound_cached(x.box,y.box,o,vel_lo,vel_hi,axis_a,axis_b,best,node_radius(x,radius_stats),node_radius(y,radius_stats)) if optimize_bounds else lower_bound(x.box,y.box,o,vel_lo,vel_hi,axis_a,axis_b,best))
				if bound>best:excluded+=count
				else:heap_push(heap,[bound,x,y,count])
	if excluded+tested!=total or separated+uncertain+witnesses!=tested or uncertain_pairs.size()!=uncertain+refined_separated:return {"status":"ACCOUNTING_ERROR"}
	var result:Dictionary={"status":"NO_CONTACT","lower_s":duration,"upper_s":duration,"tested":tested,"excluded":excluded,"total":total,"separated":separated,"unresolved":uncertain,"legacy_unresolved":uncertain_pairs.size(),"refined_separated":refined_separated,"refinement_nodes":refinement_nodes,"refinement_active":activate_refinement,"uncertain_pairs":uncertain_pairs,"witnesses":witnesses,"degenerate_tested":degenerate_tested,"seed_checks":seed_checks,"seed_valid":seed_valid,"node_visits":visits,"build_us":build_us,"query_us":Time.get_ticks_usec()-start-build_us}
	if witness_id.x>=0:
		result["lower_s"]=minf(earliest,best);result["upper_s"]=best
		result["witness_pair"]=[witness_id.x,witness_id.y]
		result["status"]="CONTACT_BRACKET" if best-float(result.lower_s)<FIRST_BRACKET_LIMIT else "UNRESOLVED"
	elif is_finite(earliest):
		result["status"]="UNRESOLVED";result["lower_s"]=earliest
	result["legacy_lower_s"]=minf(legacy_earliest,best) if is_finite(legacy_earliest) else duration
	result["bound_optimized"]=optimize_bounds
	result["static_optimized"]=optimize_static
	result["prepare_us"]=prepare_us;result["static_us"]=static_us;result["tree_us"]=tree_us
	result["radius_computations"]=radius_stats[0];result["radius_cache_hits"]=radius_stats[1]
	return result
