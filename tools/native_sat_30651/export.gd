extends SceneTree
const R=preload("res://angular.gd")
func _initialize()->void:
	call_deferred("run")
func run()->void:
	var rng:=RandomNumberGenerator.new();rng.seed=30651303
	var out:=FileAccess.open("res://corpus.bin",FileAccess.WRITE)
	var rows:Array=[]
	var count:int=0
	for i in range(4096):
		var a:Array=[];var b:Array=[]
		for j in range(3):
			a.append([rng.randf_range(-4,4),rng.randf_range(-4,4),rng.randf_range(-4,4)])
			b.append([rng.randf_range(-4,4),rng.randf_range(-4,4),rng.randf_range(-4,4)])
		var o:Array=[rng.randf_range(-8,8),rng.randf_range(-8,8),rng.randf_range(-8,8)]
		var v:Array=[rng.randf_range(-20,20),rng.randf_range(-20,20),rng.randf_range(-20,20)]
		var ac:Array=[rng.randf_range(-2,2),rng.randf_range(-2,2),rng.randf_range(-2,2)]
		var wa:Array=[rng.randf_range(-3,3),rng.randf_range(-3,3),rng.randf_range(-3,3)]
		var wb:Array=[rng.randf_range(-3,3),rng.randf_range(-3,3),rng.randf_range(-3,3)]
		var t:float=rng.randf_range(0,2)
		# Coplanar, contact, near-tangent, collinear, point and arbitrary motion.
		if i%8==0:
			a=[[0.0,0.0,0.0],[2.0,0.0,0.0],[0.0,0.0,2.0]]
			b=a.duplicate(true)
			o=[float(i%5)*0.5,float(i%3)*5e-8,0.0];v=[0.0,0.0,0.0];ac=v.duplicate();wa=v.duplicate();wb=v.duplicate();t=0.0
		elif i%8==1:
			a[2]=a[1].duplicate();t=0.0
		elif i%8==2:
			b[1]=b[0].duplicate();b[2]=b[0].duplicate();t=0.0
		elif i%8==3:
			wa=[0.0,wa[1],0.0];wb=[0.0,wb[1],0.0]
		var g:float=R.sample_fast(a,b,o,v,ac,wa,wb,t,INF,true)
		for cutoff in [0.0,0.15*float(i%11),g if is_finite(g) else 0.0,INF]:
			var expected:float=R.sample_fast(a,b,o,v,ac,wa,wb,t,cutoff,true)
			for tri in [a,b]:
				for p in tri:
					for x in p:out.store_double(x)
			for vec in [o,v,ac,wa,wb]:
				for x in vec:out.store_double(x)
			out.store_double(t);out.store_double(cutoff);out.store_double(expected)
			rows.append([a,b,o,v,ac,wa,wb,t,cutoff])
			count+=1
	out.close()
	var trials:Array=[]
	var checksum:int=0
	for trial in range(5):
		var start:int=Time.get_ticks_usec()
		for q in rows:
			var g:float=R.sample_fast(q[0],q[1],q[2],q[3],q[4],q[5],q[6],q[7],q[8],true)
			if g>q[8]:checksum+=1
		trials.append(Time.get_ticks_usec()-start)
	print("APEX_CPP_GODOT_REFERENCE "+JSON.stringify({"cases":4096,"rows":count,"times_us":trials,"checksum":checksum}))
	quit()
