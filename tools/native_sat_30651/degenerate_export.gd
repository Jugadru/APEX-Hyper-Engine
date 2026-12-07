extends SceneTree
const R=preload("res://experimental/hyper2/contact_triangle_angular_30651.gd")
const B=preload("res://experimental/hyper2/contact_triangle_bvh_30651.gd")
const CODES={"INVALID":0,"DEGENERATE_OR_INVALID":1,"UNRESOLVED":2,"NO_CONTACT":3,"CONTACT_BRACKET":4}
func _initialize()->void:
	call_deferred("run")
func write_v(out:FileAccess,p:Vector3)->void:
	out.store_double(p.x);out.store_double(p.y);out.store_double(p.z)
func write_motion(out:FileAccess,q:Array,start:int)->void:
	for i in range(start,start+5):write_v(out,q[i])
	out.store_double(q[start+5])
func write_mesh(out:FileAccess,m:Array)->void:
	out.store_double(m.size())
	for t in m:
		for p in t:write_v(out,p)
func random_v(rng:RandomNumberGenerator,extent:float)->Vector3:
	return Vector3(rng.randf_range(-extent,extent),rng.randf_range(-extent,extent),rng.randf_range(-extent,extent))
func run()->void:
	var z:=Vector3.ZERO
	var point:=PackedVector3Array([z,z,z])
	var segment:=PackedVector3Array([z,Vector3.RIGHT,Vector3.RIGHT*2])
	var flat:=PackedVector3Array([z,Vector3.RIGHT*2,Vector3.BACK*2])
	var near:=PackedVector3Array([z,Vector3.RIGHT,Vector3(2,0,1e-16)])
	var fixed:Array=[
		[point,point,Vector3.UP,z,z,z,z,0.1,0.0],
		[segment,flat,Vector3.UP,z,z,z,z,0.1,0.0],
		[point,flat,z,z,z,z,z,0.0,0.0],
		[segment,flat,Vector3.UP,Vector3.DOWN*2,z,z,z,1.0,0.0],
		[segment,flat,Vector3.UP,z,z,Vector3(0,0,0.1),z,0.1,0.0],
		[point,flat,Vector3(0,5e-8,0),z,z,z,z,0.0,0.0],
		[point,point,Vector3(3,0,0),Vector3.LEFT*4,z,z,z,1.0,0.25],
		[segment,segment,Vector3(0,0,1),z,z,Vector3(0,0.4,0),Vector3(0,-0.5,0),0.3,0.0],
		[near,flat,Vector3(0,1,0),z,Vector3.DOWN*2,z,z,1.0,0.1],
		[flat,point,Vector3.DOWN,z,z,z,z,0.3,0.3],
		[point,segment,Vector3(0,5e-8,0),z,z,z,z,0.1,0.0],
		[point,point,Vector3.RIGHT,z,z,z,z,0.0,0.0],
		[point,flat,Vector3(0,0.25,0),Vector3.DOWN,z,Vector3(0.3,0.1,0.4),Vector3(0.2,0.1,-0.3),0.5,0.1],
		[near,segment,z,z,z,z,z,0.0,0.0]
	]
	var invalid:Array=[
		[point,flat,z,z,z,z,z,-1.0,0.0],
		[point,flat,z,z,z,z,z,0.1,0.2],
		[point,flat,Vector3(INF,0,0),z,z,z,z,0.1,0.0],
		[point,flat,Vector3(10001,0,0),z,z,z,z,0.1,0.0],
		[PackedVector3Array([z,z,Vector3(INF,0,0)]),flat,z,z,z,z,z,0.1,0.0],
		[point,flat,z,z,z,z,z,INF,0.0]
	]
	var rows:Array=fixed.duplicate()
	var rng:=RandomNumberGenerator.new();rng.seed=30651305
	for i in range(128):
		var p:Vector3=random_v(rng,2.0);var q:Vector3=random_v(rng,2.0)
		var a:=PackedVector3Array([p,p,q])
		if i%3==0:a[2]=p
		var b:=PackedVector3Array([random_v(rng,2.0),random_v(rng,2.0),random_v(rng,2.0)])
		if i%4==0:b[2]=b[1]
		var t:float=rng.randf_range(0.01,0.5)
		rows.append([a,b,random_v(rng,3.0),random_v(rng,5.0),random_v(rng,2.0),random_v(rng,2.0),random_v(rng,2.0),t,t*0.25 if i%2==0 else 0.0])
	var meshes:Array=[]
	for q in rows:
		meshes.append([[q[0]],[q[1]],q[2],q[3],q[4],q[5],q[6],q[7],[]])
	# A degenerate cannot masquerade as a contact; a regular face may still
	# provide an independent witness, including when a degenerate seed is supplied.
	meshes.append([[point,flat],[flat],z,z,z,z,z,0.0,[0,0]])
	meshes.append([[point,flat],[flat],z,z,z,z,z,0.0,[1,0]])
	rows.append_array(invalid)
	var out:=FileAccess.open("res://degenerate-pairs.bin",FileAccess.WRITE)
	if out==null:quit(1);return
	var counts:Array=[0,0,0,0,0];var nodes:int=0
	for q in rows:
		var h:Dictionary=R.sweep_degenerate(q[0],q[1],q[2],q[3],q[4],q[5],q[6],q[7],q[8])
		var code:int=CODES[h.status];counts[code]+=1;nodes+=int(h.get("nodes",0))
		for shape in [q[0],q[1]]:
			for p in shape:write_v(out,p)
		write_motion(out,q,2)
		out.store_double(q[8]);out.store_double(code)
		for x in [h.get("lower_s",0.0),h.get("upper_s",0.0),0.0,h.get("nodes",0)]:out.store_double(x)
	out.close()
	print("APEX_GODOT_DEGENERATE_PAIRS "+JSON.stringify({"rows":rows.size(),"fixed":fixed.size(),"random":128,"invalid":invalid.size(),"statuses":counts,"nodes":nodes}))
	var m:=FileAccess.open("res://degenerate-meshes.bin",FileAccess.WRITE)
	if m==null:quit(1);return
	m.store_double(meshes.size())
	for i in range(meshes.size()):
		var q:Array=meshes[i]
		write_mesh(m,q[0]);write_mesh(m,q[1]);write_motion(m,q,2)
		m.store_double(0.0 if q[8].is_empty() else float(q[8][0]+1))
		m.store_double(0.0 if q[8].is_empty() else float(q[8][1]+1))
		var r:Dictionary=B.first_contact(q[0],q[1],q[2],q[3],q[4],q[5],q[6],q[7],4,100000,true,[],q[8],true,true,true,true,true,true)
		if r.status not in ["CONTACT_BRACKET","NO_CONTACT","UNRESOLVED"]:quit(1);return
		r["index"]=i+1
		r["witness_pair"]=r.get("witness_pair",[-1,-1])
		print("APEX_GODOT_DEGENERATE_MESH "+JSON.stringify(r,"",true,true))
	m.close()
	quit(0)
