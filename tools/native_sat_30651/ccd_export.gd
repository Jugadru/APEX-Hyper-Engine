extends SceneTree
const R=preload("res://angular.gd")
const CODES={"INVALID":0,"DEGENERATE_OR_INVALID":1,"UNRESOLVED":2,"NO_CONTACT":3,"CONTACT_BRACKET":4}
func _initialize()->void:
	call_deferred("run")
func vec(a:Array)->Vector3:
	return Vector3(a[0],a[1],a[2])
func tri(a:Array)->PackedVector3Array:
	var result:=PackedVector3Array()
	for p in a:result.append(vec(p))
	return result
func evaluate(q:Array)->Dictionary:
	return R.sweep(q[0],q[1],q[2],q[3],q[4],q[5],q[6],q[7],q[8],true,true,true)
func run()->void:
	var a:=PackedVector3Array([Vector3(0,0,0),Vector3(2,0,0),Vector3(0,0,2)])
	var b:=PackedVector3Array([Vector3(0,0,0),Vector3(2,0,0),Vector3(0,0,2)])
	var z:=Vector3.ZERO
	# A point at radius 2 crosses height 1 at asin(1/2).
	var vertical:=PackedVector3Array([Vector3(0,0,0),Vector3(2,0,0),Vector3(0,0,2)])
	var side:=PackedVector3Array([Vector3(0,0,0),Vector3(0,2,0),Vector3(0,0,-2)])
	var wide:=PackedVector3Array([Vector3(-4,0,-4),Vector3(4,0,-4),Vector3(0,0,4)])
	var cases:Array=[
		[a,b,Vector3(3,0,0),Vector3(-10,0,0),z,z,z,0.5,"CONTACT_BRACKET",0.1],
		[a,b,Vector3(5,0,0),z,z,z,Vector3(0,3,0),0.5,"NO_CONTACT",0.5],
		[a,b,Vector3(0.2,0,0.2),z,z,z,z,0.0,"CONTACT_BRACKET",0.0],
		[a,b,Vector3(0,0.00000005,0),z,z,z,z,0.2,"UNRESOLVED",-1.0],
		[a,b,Vector3(3,0,0),z,Vector3(-8,0,0),z,z,1.0,"CONTACT_BRACKET",0.5],
		[a,vertical,Vector3(0,1,0),z,z,z,Vector3(0,0,-1),1.0,"CONTACT_BRACKET",PI/6.0],
		[a,b,Vector3(0,1,0),z,z,z,Vector3(1,0,0),1.0,"CONTACT_BRACKET",PI/6.0],
		[a,b,Vector3(0,1,0),z,z,z,Vector3(0,1,0),1.0,"NO_CONTACT",1.0],
		[a,b,Vector3(0,1,0),z,z,z,Vector3(0,0,-1),0.4,"NO_CONTACT",0.4],
		[a,b,Vector3(0,1,0),z,z,z,Vector3(0,0,-1),0.0,"NO_CONTACT",0.0],
		[a,b,Vector3(0,2,0),Vector3(0,-10,0),z,z,z,0.35,"UNRESOLVED",-1.0],
		[side,side,Vector3(1,0,0),z,z,z,Vector3(0,1,0),1.0,"CONTACT_BRACKET",PI/6.0],
		[wide,b,Vector3(0,1,0),z,z,Vector3(0,0.2,0),Vector3(0,0,-1),1.0,"CONTACT_BRACKET",PI/6.0]
	]
	var rows:Array=[]
	for c in cases:
		rows.append([c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],0.0])
		rows.append([c[1],c[0],-Vector3(c[2]),-Vector3(c[3]),-Vector3(c[4]),c[6],c[5],c[7],0.0])
	for w in [Vector3(0.3,0.2,-1),Vector3(-0.2,0.4,-1),Vector3(0.5,-0.3,-1)]:
		rows.append([wide,b,Vector3.UP,z,z,Vector3(0,0.2,0),w,1.0,0.0])
		rows.append([b,wide,Vector3.DOWN,z,z,w,Vector3(0,0.2,0),1.0,0.0])
	# Invalid or degenerate, zero-duration and nonzero-begin boundaries.
	rows.append_array([
		[a,b,z,z,z,z,z,-1.0,0.0],
		[a,b,z,z,z,Vector3(INF,0,0),z,1.0,0.0],
		[a,PackedVector3Array([z,Vector3.RIGHT,Vector3.RIGHT*2]),z,z,z,z,z,1.0,0.0],
		[a,b,Vector3(10001,0,0),z,z,z,z,1.0,0.0],
		[a,b,z,z,z,z,z,0.5,0.6],
		[a,b,z,z,z,z,z,0.5,-0.1],
		[a,b,z,z,z,z,z,INF,0.0],
		[a,b,Vector3(3,0,0),Vector3(-10,0,0),z,z,z,0.5,0.2],
		[a,b,Vector3(3,0,0),Vector3(-10,0,0),z,z,z,0.05,0.05],
		[a,b,Vector3(0,0.00000005,0),z,z,z,z,0.2,0.1]
	])
	var fixed_count:int=rows.size()
	var rng:=RandomNumberGenerator.new();rng.seed=30651304
	for i in range(256):
		var pa:=PackedVector3Array();var pb:=PackedVector3Array()
		for j in range(3):
			pa.append(Vector3(rng.randf_range(-2,2),rng.randf_range(-2,2),rng.randf_range(-2,2)))
			pb.append(Vector3(rng.randf_range(-2,2),rng.randf_range(-2,2),rng.randf_range(-2,2)))
		var o:=Vector3(rng.randf_range(-4,4),rng.randf_range(-4,4),rng.randf_range(-4,4))
		var v:=Vector3(rng.randf_range(-8,8),rng.randf_range(-8,8),rng.randf_range(-8,8))
		var ac:=Vector3(rng.randf_range(-2,2),rng.randf_range(-2,2),rng.randf_range(-2,2))
		var wa:=Vector3(rng.randf_range(-3,3),rng.randf_range(-3,3),rng.randf_range(-3,3))
		var wb:=Vector3(rng.randf_range(-3,3),rng.randf_range(-3,3),rng.randf_range(-3,3))
		var duration:float=rng.randf_range(0.01,0.5)
		rows.append([pa,pb,o,v,ac,wa,wb,duration,duration*0.25 if i%3==0 else 0.0])
	var historical:Array=JSON.parse_string(FileAccess.get_file_as_string("res://ccd_motion.json"))
	for h in historical:
		var m:Dictionary=h.motion
		rows.append([tri(m.a),tri(m.b),vec(m.offset),vec(m.velocity),z,vec(m.wa),vec(m.wb),h.duration,h.begin])
	var out:=FileAccess.open("res://ccd.bin",FileAccess.WRITE)
	var counts:Array=[0,0,0,0,0];var nodes:int=0
	for q in rows:
		var hit:Dictionary=evaluate(q)
		var code:int=CODES[hit.status]
		counts[code]+=1;nodes+=int(hit.get("nodes",0))
		for shape in [q[0],q[1]]:
			for p in shape:
				out.store_double(p.x);out.store_double(p.y);out.store_double(p.z)
		for p in [q[2],q[3],q[4],q[5],q[6]]:
			out.store_double(p.x);out.store_double(p.y);out.store_double(p.z)
		out.store_double(q[7]);out.store_double(q[8]);out.store_double(code)
		out.store_double(hit.get("lower_s",0.0));out.store_double(hit.get("upper_s",0.0));out.store_double(hit.get("witness_gap",0.0));out.store_double(hit.get("nodes",0))
	out.close()
	var trials:Array=[];var checksum:int=0
	for trial in range(5):
		var start:int=Time.get_ticks_usec()
		for q in rows:
			var h:Dictionary=evaluate(q)
			checksum+=int(CODES[h.status])+int(h.get("nodes",0))
		trials.append(Time.get_ticks_usec()-start)
	print("APEX_GODOT_CCD "+JSON.stringify({"rows":rows.size(),"fixed":fixed_count,"random":256,"historical":historical.size(),"statuses":counts,"nodes":nodes,"times_us":trials,"checksum":checksum}))
	quit()
