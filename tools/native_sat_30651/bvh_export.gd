extends SceneTree
const B=preload("res://experimental/hyper2/contact_triangle_bvh_30651.gd")
const CODES={"INVALID":0,"DEGENERATE_OR_INVALID":1,"BUDGET_EXCEEDED":2,"COMPLETE":3,"ACCOUNTING_ERROR":4}
func _initialize()->void:
	call_deferred("run")
func make_mesh(n:int,degenerate:bool=false)->Array:
	var a:Array=[]
	for i in range(n):
		var p:=Vector3(float(i%128)*4.0,0.0,float(i/128)*4.0)
		var t:=PackedVector3Array([p,p+Vector3.RIGHT,p+Vector3.BACK])
		if degenerate and i%100==0:t[2]=t[1]
		a.append(t)
	return a
func evaluate(q:Array)->Dictionary:
	return B.candidates(q[0],q[1],q[2],q[3],q[4],q[5],q[6],q[7],q[8],q[9],q[10])
func write_v(out:FileAccess,p:Vector3)->void:
	out.store_double(p.x);out.store_double(p.y);out.store_double(p.z)
func check(h:Dictionary)->int:
	return int(CODES[h.status])+int(h.get("total",0))+int(h.get("culled",0))+int(h.get("leaf_checks",0))+int(h.get("node_visits",0))+h.get("pairs",[]).size()
func run()->void:
	var z:=Vector3.ZERO
	var a:Array=make_mesh(32);var b:Array=make_mesh(37);var d:Array=make_mesh(32,true)
	var large:Array=make_mesh(28928,true)
	var cases:Array=[
		[a,b,z,z,z,z,z,0.0,4,100000,false],
		[a,b,Vector3(100,0,0),z,z,z,z,0.0,4,100000,false],
		[a,b,Vector3(2,0,0),Vector3(-2,0,0),z,z,z,1.0,1,100000,false],
		[a,b,Vector3(2,0,0),Vector3(-2,0,0),Vector3(-1,0,0),Vector3(0,0.2,0),Vector3(0,0.3,0),0.25,8,100000,false],
		[a,b,Vector3(0,1,0),z,z,Vector3(0.3,0,0.4),Vector3(0.1,0.4,0.2),0.1,32,100000,false],
		[d,b,z,z,z,z,z,0.0,4,100000,true],
		[d,b,z,z,z,z,z,0.0,4,100000,false],
		[a,b,z,z,z,z,z,0.0,4,1,false],
		[[],b,z,z,z,z,z,0.0,4,100000,false],
		[a,b,z,z,z,z,z,-0.1,4,100000,false],
		[a,b,Vector3(10001,0,0),z,z,z,z,0.0,4,100000,false],
		[large,large,Vector3(0.15,0,0),z,z,z,z,0.0,4,100000,true]
	]
	var out:=FileAccess.open("res://bvh.bin",FileAccess.WRITE)
	out.store_double(cases.size())
	var statuses:Array=[0,0,0,0,0]
	var total:int=0;var culled:int=0;var pairs:int=0;var visits:int=0
	for q in cases:
		var h:Dictionary=evaluate(q)
		for shape in [q[0],q[1]]:
			out.store_double(shape.size())
			for t in shape:
				for p in t:write_v(out,p)
		for p in [q[2],q[3],q[4],q[5],q[6]]:write_v(out,p)
		for x in [q[7],q[8],q[9],int(q[10])]:out.store_double(x)
		var code:int=CODES[h.status];statuses[code]+=1
		var candidate_pairs:Array=h.get("pairs",[])
		for x in [code,h.get("total",0),h.get("culled",0),h.get("leaf_checks",0),h.get("node_visits",0),candidate_pairs.size()]:out.store_double(x)
		for p in candidate_pairs:
			out.store_double(p.x);out.store_double(p.y)
		total+=int(h.get("total",0));culled+=int(h.get("culled",0));pairs+=candidate_pairs.size();visits+=int(h.get("node_visits",0))
	out.close()
	var times:Array=[];var checksum:int=0
	for trial in range(3):
		var start:int=Time.get_ticks_usec()
		for q in cases:checksum+=check(evaluate(q))
		times.append(Time.get_ticks_usec()-start)
	print("APEX_GODOT_BVH "+JSON.stringify({"cases":cases.size(),"large_faces_each":28928,"statuses":statuses,"total":total,"culled":culled,"pairs":pairs,"visits":visits,"times_us":times,"checksum":checksum}))
	quit()
