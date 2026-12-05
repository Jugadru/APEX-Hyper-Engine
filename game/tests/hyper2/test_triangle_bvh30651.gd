extends SceneTree
const B=preload("res://experimental/hyper2/contact_triangle_bvh_30651.gd")
const R=preload("res://experimental/hyper2/contact_triangle_angular_30651.gd")
func _initialize()->void:call_deferred("run")
func tri(x:float,z:float)->PackedVector3Array:
	return PackedVector3Array([Vector3(x,0,z),Vector3(x+2,0,z),Vector3(x,0,z+2)])
func grid_mesh(n:int)->Array:
	var out:Array=[]
	for i in range(n):out.append(tri(0.0,float(i)*8.0))
	return out
func run()->void:
	var z:=Vector3.ZERO
	var a:Array=grid_mesh(8);var b:Array=grid_mesh(8)
	var small:Array=[tri(0,0),tri(0,8)]
	var cases:Array=[
		[a,b,Vector3(3,0,0),Vector3(-10,0,0),z,z,z,0.5],
		[a,b,Vector3(40,0,0),z,z,z,z,0.5],
		[a,b,Vector3(3,0,0),z,Vector3(-8,0,0),z,z,1.0],
		[small,small,Vector3(0,1,0),z,z,z,Vector3(0,0,-1),1.0],
		[small,small,Vector3(0,0.00000005,0),z,z,z,z,0.0],
		[small,small,Vector3(20,0,0),z,z,Vector3(0.2,0.3,0.4),Vector3(-0.3,0.1,0.2),0.2],
		[small,small,Vector3(0,1,0),z,z,Vector3(0,0.2,0),Vector3(0.3,0.2,-1),0.8],
		[a,b,z,z,z,z,z,0.0]
	]
	var failures:Array=[];var passed:int=0;var invalid:int=0
	var total:int=0;var culled:int=0;var candidates_count:int=0;var witnesses:int=0;var unresolved:int=0;var exhaustive_us:int=0;var bvh_us:int=0
	for k in range(cases.size()):
		var c:Array=cases[k]
		var h:Dictionary=B.candidates(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],1)
		var q:Dictionary=B.candidates(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],4)
		var reverse:Dictionary=B.candidates(c[1],c[0],-Vector3(c[2]),-Vector3(c[3]),-Vector3(c[4]),c[6],c[5],c[7],2)
		if h.status!="COMPLETE" or q.status!="COMPLETE" or reverse.status!="COMPLETE":
			failures.append({"case":k,"forward":h.status,"other":q.status,"reverse":reverse.status});continue
		var repeat:Dictionary=B.candidates(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],1)
		var ok:bool=h.pairs==q.pairs and h.pairs==repeat.get("pairs",[]) and h.total==c[0].size()*c[1].size() and h.culled+h.pairs.size()==h.total
		# The reversed frame has different conservative translation
		# padding, so candidate sets need not be identical under swap.
		# Every nonexcluded narrow-phase witness must survive BOTH.
		var start:int=Time.get_ticks_usec()
		for i in range(c[0].size()):
			for j in range(c[1].size()):
				var result:Dictionary=R.sweep(c[0][i],c[1][j],c[2],c[3],c[4],c[5],c[6],c[7])
				if result.status=="CONTACT_BRACKET":witnesses+=1
				elif result.status=="UNRESOLVED":unresolved+=1
				elif result.status!="NO_CONTACT":ok=false
				if result.status!="NO_CONTACT" and (not h.pairs.has(Vector2i(i,j)) or not reverse.pairs.has(Vector2i(j,i))):
					ok=false
					failures.append({"case":k,"missing_pair":[i,j],"narrow_status":result.status})
		exhaustive_us+=Time.get_ticks_usec()-start
		bvh_us+=int(h.build_us)+int(h.query_us)
		total+=int(h.total);culled+=int(h.culled);candidates_count+=h.pairs.size()
		if k==1:ok=ok and h.pairs.is_empty()
		if ok:passed+=1
		else:failures.append({"case":k,"status":"FAIL"})
	if B.candidates([],b,z,z,z,z,z,1).status=="DEGENERATE_OR_INVALID":invalid+=1
	if B.candidates(a,[PackedVector3Array([z,Vector3.RIGHT,Vector3.RIGHT*2])],z,z,z,z,z,1).status=="DEGENERATE_OR_INVALID":invalid+=1
	if B.candidates(a,b,z,z,z,z,z,-1).status=="INVALID":invalid+=1
	if B.candidates(a,b,z,z,z,z,z,1,0).status=="INVALID":invalid+=1
	var refit_pass:int=0
	var initial:Dictionary=B.candidates(a,b,z,z,z,z,z,0.0,4)
	if initial.status=="COMPLETE":
		for c in [cases[0],cases[1],cases[2],cases[7]]:
			var refreshed:Dictionary=B.candidates(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],4,100000,false,initial.topologies,true)
			if refreshed.status=="COMPLETE" and refreshed.reused and refreshed.matched:refit_pass+=1
		var malformed:Array=initial.topologies.duplicate(true)
		var leaf:Dictionary=malformed[0].left
		leaf.ids[1]=leaf.ids[0]
		if B.candidates(a,b,z,z,z,z,z,0.0,4,100000,false,malformed,true).status=="INVALID_TOPOLOGY":refit_pass+=1
		if B.candidates(a,b,z,z,z,z,z,0.0,4,100000,false,[initial.topologies[0]],true).status=="INVALID_TOPOLOGY":refit_pass+=1
	print("HYPER30651_BVH_REFIT_FIXTURES "+JSON.stringify({"passed":refit_pass,"cases":6}))
	var budget_ok:bool=B.candidates(a,b,z,z,z,z,z,0,4,1).status=="BUDGET_EXCEEDED"
	var point:=PackedVector3Array([z,z,z])
	var segment:=PackedVector3Array([z,Vector3.RIGHT,Vector3.RIGHT*2])
	var flat:=tri(0,0)
	var fallback_pass:int=0
	if R.sweep_degenerate(point,point,Vector3.UP,z,z,z,z,0.1).status=="NO_CONTACT":fallback_pass+=1
	if R.sweep_degenerate(segment,flat,Vector3.UP,z,z,z,z,0.1).status=="NO_CONTACT":fallback_pass+=1
	if R.sweep_degenerate(point,flat,z,z,z,z,z,0.0).status=="UNRESOLVED":fallback_pass+=1
	if R.sweep_degenerate(segment,flat,Vector3.UP,Vector3.DOWN*2,z,z,z,1.0).status=="UNRESOLVED":fallback_pass+=1
	if R.sweep_degenerate(segment,flat,Vector3.UP,z,z,Vector3(0,0,0.1),z,0.1).status=="NO_CONTACT":fallback_pass+=1
	var deg_bvh:Dictionary=B.candidates([point,segment],[flat],z,z,z,z,z,0.0,4,100,true)
	if deg_bvh.status=="COMPLETE" and deg_bvh.total==2 and deg_bvh.pairs.size()==2:fallback_pass+=1
	if B.candidates([PackedVector3Array([z,z,Vector3(INF,0,0)])],[flat],z,z,z,z,z,0.0,4,100,true).status=="DEGENERATE_OR_INVALID":fallback_pass+=1
	print("HYPER30651_DEGENERATE_FIXTURES "+JSON.stringify({"passed":fallback_pass,"cases":7}))
	var temporal_pass:int=0
	var temporal_total:int=0
	for c in [cases[0],cases[1],cases[2],cases[7]]:
		var h:Dictionary=B.first_contact(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],4,100000,false,initial.get("topologies",[]))
		var reference:float=INF;var reference_lower:float=INF;var reference_uncertain:bool=false
		for i in range(c[0].size()):
			for j in range(c[1].size()):
				var hit:Dictionary=R.sweep(c[0][i],c[1][j],c[2],c[3],c[4],c[5],c[6],c[7])
				if hit.status=="CONTACT_BRACKET":
					reference=minf(reference,float(hit.upper_s));reference_lower=minf(reference_lower,float(hit.lower_s))
				elif hit.status=="UNRESOLVED":
					reference_uncertain=true;reference_lower=minf(reference_lower,float(hit.lower_s))
		var valid:bool=h.get("tested",-1)+h.get("excluded",-1)==c[0].size()*c[1].size()
		if is_finite(reference):
			valid=valid and h.status=="CONTACT_BRACKET" and float(h.lower_s)<=reference+0.000002 and float(h.upper_s)>=reference_lower-0.000002 and absf(float(h.upper_s)-reference)<0.000002
		elif reference_uncertain:valid=valid and h.status=="UNRESOLVED"
		else:valid=valid and h.status=="NO_CONTACT"
		if valid:temporal_pass+=1
		else:failures.append({"temporal":h,"reference":reference if is_finite(reference) else -1.0})
		temporal_total+=1
	var known:Dictionary=B.first_contact([tri(0,0)],[tri(0,0)],Vector3(3,0,0),Vector3(-10,0,0),z,z,z,0.5)
	if known.status=="CONTACT_BRACKET" and float(known.lower_s)<=0.1000001 and absf(float(known.upper_s)-0.1)<0.000002:temporal_pass+=1
	temporal_total+=1
	var capped:Dictionary=B.first_contact(a,b,z,z,z,z,z,0.0,4,1)
	if capped.status=="BUDGET_EXCEEDED":temporal_pass+=1
	temporal_total+=1
	var point_time:Dictionary=B.first_contact([point],[flat],z,z,z,z,z,0.0,4,100,true)
	if point_time.status=="UNRESOLVED":temporal_pass+=1
	temporal_total+=1
	if R.sweep(flat,flat,z,z,z,z,z,0.1,0.2).status=="INVALID":temporal_pass+=1
	temporal_total+=1
	print("HYPER30651_TEMPORAL_BVH_FIXTURES "+JSON.stringify({"cases":temporal_total,"passed":temporal_pass,"failures":failures}))
	var directional_pass:int=0
	# Vertical invariance under yaw, moving apart, opposite-axis time
	# windows that do not overlap, and a verified seed hint.
	var yaw:Dictionary=B.first_contact([flat],[flat],Vector3.UP,z,z,Vector3.UP,Vector3.DOWN,1.0)
	if yaw.status=="NO_CONTACT" and yaw.tested==0:directional_pass+=1
	var away:Dictionary=B.first_contact([flat],[flat],Vector3(3,0,0),Vector3.RIGHT,z,z,z,1.0)
	if away.status=="NO_CONTACT" and away.tested==0:directional_pass+=1
	var disjoint:Dictionary=B.first_contact([flat],[flat],Vector3(3,0,-10),Vector3(-10,0,10),z,z,z,1.0)
	if disjoint.status=="NO_CONTACT" and disjoint.tested==0:directional_pass+=1
	var seeded:Dictionary=B.first_contact([flat],[flat],Vector3(3,0,0),Vector3(-10,0,0),z,z,z,0.5,4,100,false,[],[0,0])
	if seeded.status=="CONTACT_BRACKET" and seeded.seed_valid and absf(float(seeded.upper_s)-0.1)<0.000002:directional_pass+=1
	var rejected:Dictionary=B.first_contact([flat],[flat],z,z,z,z,z,0.1,4,100,false,[],[0,1])
	if rejected.status=="INVALID_SEED":directional_pass+=1
	# A bad hint must not prevent discovery of another contact.
	var missed_seed:Dictionary=B.first_contact([flat],[tri(0,8),flat],Vector3(3,0,0),Vector3(-10,0,0),z,z,z,0.5,4,100,false,[],[0,0])
	if missed_seed.status=="CONTACT_BRACKET" and not missed_seed.seed_valid and missed_seed.witness_pair==[0,1]:directional_pass+=1
	print("HYPER30651_TEMPORAL_DIRECTIONAL_FIXTURES "+JSON.stringify({"cases":6,"passed":directional_pass}))
	var activation_pass:int=0
	var near_offset:=Vector3(0,5e-8,0)
	var legacy:Dictionary=B.first_contact([flat],[flat],near_offset,z,z,z,z,0.0)
	var active:Dictionary=B.first_contact([flat],[flat],near_offset,z,z,z,z,0.0,4,100,false,[],[],true)
	if legacy.status=="UNRESOLVED" and legacy.unresolved==1 and active.status=="NO_CONTACT" and active.unresolved==0 and active.refined_separated==1 and active.tested==legacy.tested and active.legacy_unresolved==1:activation_pass+=1
	var overlap:Dictionary=B.first_contact([flat],[flat],z,z,z,z,z,0.0,4,100,false,[],[],true)
	if overlap.status=="CONTACT_BRACKET" and overlap.refined_separated==0 and overlap.upper_s==0.0:activation_pass+=1
	var deg:Dictionary=B.first_contact([point],[flat],z,z,z,z,z,0.0,4,100,true,[],[],true)
	if deg.status=="UNRESOLVED" and deg.refined_separated==0:activation_pass+=1
	var unsupported:Dictionary=B.first_contact([flat],[flat],near_offset,z,z,z,z,0.3,4,100,false,[],[],true)
	if unsupported.status=="UNRESOLVED" and unsupported.refined_separated==0:activation_pass+=1
	print("HYPER30651_REFINEMENT_ACTIVATION_FIXTURES "+JSON.stringify({"cases":4,"passed":activation_pass}))
	var bounds_pass:int=0
	var rng:=RandomNumberGenerator.new();rng.seed=30651
	for k in range(4096):
		var ba:Array=[];var bb:Array=[];var offset:Array=[];var vl:Array=[];var vh:Array=[];var wa:Array=[];var wb:Array=[]
		for i in range(3):
			ba.append(rng.randf_range(-4,4));bb.append(rng.randf_range(-4,4));offset.append(rng.randf_range(-8,8));vl.append(rng.randf_range(-20,0));vh.append(rng.randf_range(0,20));wa.append(0.0 if k%3==0 else rng.randf_range(0,3));wb.append(0.0 if k%3==0 else rng.randf_range(0,3))
		for i in range(3):
			ba.append(ba[i]+rng.randf_range(0,3));bb.append(bb[i]+rng.randf_range(0,3))
		var t:float=rng.randf_range(0,2)
		if B.lower_bound(ba,bb,offset,vl,vh,wa,wb,t)==B.lower_bound_cached(ba,bb,offset,vl,vh,wa,wb,t,B.box_radius(ba),B.box_radius(bb)):bounds_pass+=1
	var search_parity:int=0
	for c in cases:
		var original:Dictionary=B.first_contact(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],4,100000,false,[],[],true,false)
		var optimized:Dictionary=B.first_contact(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],4,100000,false,[],[],true,true)
		for key in ["build_us","query_us","bound_optimized","radius_computations","radius_cache_hits","static_optimized","prepare_us","static_us","tree_us"]:
			original.erase(key);optimized.erase(key)
		if original==optimized:search_parity+=1
	print("HYPER30651_BOUND_OPTIMIZATION_FIXTURES "+JSON.stringify({"bounds":4096,"bounds_pass":bounds_pass,"search_cases":cases.size(),"search_pass":search_parity}))
	var static_rng:=RandomNumberGenerator.new();static_rng.seed=3065103
	var points:Array=[]
	for i in range(28928):
		var vertices:Array=[]
		for j in range(3):vertices.append([static_rng.randf_range(-4,4),static_rng.randf_range(-4,4),static_rng.randf_range(-4,4)])
		if i%100==0:vertices[2]=vertices[1]
		points.append(vertices)
	var input_bytes:PackedByteArray=var_to_bytes(points)
	var zero:Array=[0.0,0.0,0.0]
	var old_boxes:Array=B.swept_boxes(points,zero,zero,zero,zero,0.0)
	var new_boxes:Array=B.static_boxes(points)
	var static_pass:int=0
	for i in range(points.size()):
		if old_boxes[i]==new_boxes[i]:static_pass+=1
	var integrated_pass:int=0
	for c in cases:
		var old:Dictionary=B.first_contact(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],4,100000,false,[],[],true,true,true,false)
		var fast:Dictionary=B.first_contact(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],4,100000,false,[],[],true,true,true,true)
		for key in ["build_us","query_us","static_optimized","prepare_us","static_us","tree_us"]:
			old.erase(key);fast.erase(key)
		if old==fast:integrated_pass+=1
	var immutable:bool=input_bytes==var_to_bytes(points)
	print("HYPER30651_STATIC_OPTIMIZATION_FIXTURES "+JSON.stringify({"boxes":points.size(),"boxes_pass":static_pass,"search_cases":cases.size(),"search_pass":integrated_pass,"immutable":immutable}))
	var ok:bool=static_pass==28928 and immutable and integrated_pass==cases.size() and bounds_pass==4096 and search_parity==cases.size() and activation_pass==4 and directional_pass==6 and temporal_pass==temporal_total and temporal_total==8 and refit_pass==6 and fallback_pass==7 and passed==cases.size() and invalid==4 and budget_ok and total==culled+candidates_count and culled>0 and witnesses>0
	print("HYPER30651_TRIANGLE_BVH "+JSON.stringify({"status":"PASS" if ok else "FAIL","cases":cases.size(),"passed":passed,"invalid":invalid,"budget_ok":budget_ok,"total_pairs":total,"culled":culled,"candidates":candidates_count,"witnesses":witnesses,"unresolved":unresolved,"bvh_us":bvh_us,"exhaustive_narrow_us":exhaustive_us,"failures":failures}))
	quit(0 if ok else 1)
