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
