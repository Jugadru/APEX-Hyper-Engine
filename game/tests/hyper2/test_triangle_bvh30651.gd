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
	var ok:bool=refit_pass==6 and fallback_pass==7 and passed==cases.size() and invalid==4 and budget_ok and total==culled+candidates_count and culled>0 and witnesses>0
	print("HYPER30651_TRIANGLE_BVH "+JSON.stringify({"status":"PASS" if ok else "FAIL","cases":cases.size(),"passed":passed,"invalid":invalid,"budget_ok":budget_ok,"total_pairs":total,"culled":culled,"candidates":candidates_count,"witnesses":witnesses,"unresolved":unresolved,"bvh_us":bvh_us,"exhaustive_narrow_us":exhaustive_us,"failures":failures}))
	quit(0 if ok else 1)
