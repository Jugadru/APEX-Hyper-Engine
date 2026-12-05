extends SceneTree
const R=preload("res://experimental/hyper2/contact_triangle_angular_30651.gd")
func _initialize()->void:call_deferred("run")
func native_witness(a:PackedVector3Array,b:PackedVector3Array,offset:Vector3,wa:Vector3,wb:Vector3,t:float)->bool:
	var aa:=PackedVector3Array();var bb:=PackedVector3Array()
	var ra:=Basis(wa.normalized(),wa.length()*t) if wa.length()>0.0 else Basis.IDENTITY
	var rb:=Basis(wb.normalized(),wb.length()*t) if wb.length()>0.0 else Basis.IDENTITY
	for p in a:aa.append(ra*p)
	for p in b:bb.append(rb*p+offset)
	for i in range(3):
		if Geometry3D.segment_intersects_triangle(aa[i],aa[(i+1)%3],bb[0],bb[1],bb[2])!=null:return true
		if Geometry3D.segment_intersects_triangle(bb[i],bb[(i+1)%3],aa[0],aa[1],aa[2])!=null:return true
	return false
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
	var passed:int=0;var invalid:int=0;var max_width:float=0.0;var failures:Array=[]
	for i in range(cases.size()):
		var c:Array=cases[i]
		var h:Dictionary=R.sweep(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7])
		var q:Dictionary=R.sweep(c[1],c[0],-Vector3(c[2]),-Vector3(c[3]),-Vector3(c[4]),c[6],c[5],c[7])
		var ok:bool=h.status==c[8] and q.status==c[8]
		if c[8]=="CONTACT_BRACKET" and ok:
			for hit in [h,q]:
				var width:float=hit.upper_s-hit.lower_s
				max_width=maxf(max_width,width)
				ok=ok and width<=0.000002 and hit.lower_s<=float(c[9])+1e-9 and hit.upper_s>=float(c[9])-1e-9
		if c[8]=="UNRESOLVED" and ok:ok=h.lower_s<=h.upper_s and q.lower_s<=q.upper_s
		if ok:passed+=1
		else:failures.append({"case":i,"forward":h,"reverse":q})
	if R.sweep(a,b,z,z,z,z,z,-1.0).status=="INVALID":invalid+=1
	if R.sweep(a,b,z,z,z,Vector3(INF,0,0),z,1.0).status=="INVALID":invalid+=1
	if R.sweep(a,PackedVector3Array([z,Vector3.RIGHT,Vector3.RIGHT*2]),z,z,z,z,z,1.0).status=="DEGENERATE_OR_INVALID":invalid+=1
	if R.sweep(a,b,Vector3(10001,0,0),z,z,z,z,1.0).status=="INVALID":invalid+=1
	var arbitrary_pass:int=0;var max_oracle_error:float=0.0
	for w in [Vector3(0.3,0.2,-1),Vector3(-0.2,0.4,-1),Vector3(0.5,-0.3,-1)]:
		var o:=Vector3(0,1,0);var wa:=Vector3(0,0.2,0)
		var h:Dictionary=R.sweep(wide,b,o,z,z,wa,w,1.0)
		var q:Dictionary=R.sweep(b,wide,-o,z,z,w,wa,1.0)
		# Sampling locates a native witness; it does not certify absence.
		var lo:float=0.0;var hi:float=-1.0
		for i in range(1,1001):
			var t:float=float(i)/1000.0
			if native_witness(wide,b,o,wa,w,t):
				hi=t;lo=t-0.001;break
		if hi<0.0 or h.status!="CONTACT_BRACKET" or q.status!="CONTACT_BRACKET":
			failures.append({"arbitrary_axis":str(w),"forward":h,"reverse":q,"native_hi":hi});continue
		for i in range(30):
			var mid:float=(lo+hi)*0.5
			if native_witness(wide,b,o,wa,w,mid):hi=mid
			else:lo=mid
		var err:float=maxf(absf(h.upper_s-hi),absf(q.upper_s-hi))
		max_oracle_error=maxf(max_oracle_error,err)
		var width:float=maxf(h.upper_s-h.lower_s,q.upper_s-q.lower_s)
		max_width=maxf(max_width,width)
		if width<=0.000002 and err<=0.000002:arbitrary_pass+=1
		else:failures.append({"arbitrary_axis":str(w),"forward":h,"reverse":q,"native_hi":hi})
	var sample_pass:int=0;var sweep_pass:int=0;var cutoff_pass:int=0;var cutoff_sweep_pass:int=0;var lazy_pass:int=0;var lazy_sweep_pass:int=0
	var rng:=RandomNumberGenerator.new();rng.seed=3065102
	for i in range(4096):
		var pa:=PackedVector3Array();var pb:=PackedVector3Array()
		for j in range(3):
			pa.append(Vector3(rng.randf_range(-4,4),rng.randf_range(-4,4),rng.randf_range(-4,4)))
			pb.append(Vector3(rng.randf_range(-4,4),rng.randf_range(-4,4),rng.randf_range(-4,4)))
		var aa:Array=R.prepare(pa);var bb:Array=R.prepare(pb)
		if aa.is_empty() or bb.is_empty():continue
		var o:Array=[rng.randf_range(-8,8),rng.randf_range(-8,8),rng.randf_range(-8,8)]
		var v:Array=[rng.randf_range(-20,20),rng.randf_range(-20,20),rng.randf_range(-20,20)]
		var ac:Array=[rng.randf_range(-2,2),rng.randf_range(-2,2),rng.randf_range(-2,2)]
		var av:Array=[rng.randf_range(-3,3),rng.randf_range(-3,3),rng.randf_range(-3,3)] if i%4!=0 else [0.0,0.0,0.0]
		var bv:Array=[0.0,rng.randf_range(-3,3),0.0] if i%3==0 else av.duplicate()
		var t:float=0.0 if i%7==0 else rng.randf_range(0,2)
		var g:float=R.sample(aa,bb,o,v,ac,av,bv,t)
		var fast:float=R.sample_fast(aa,bb,o,v,ac,av,bv,t)
		if g==fast or (is_nan(g) and is_nan(fast)):sample_pass+=1
		var valid_cutoff:bool=true
		for threshold in [float(i%11)*0.15,0.0,g]:
			var partial:float=R.sample_fast(aa,bb,o,v,ac,av,bv,t,threshold)
			valid_cutoff=valid_cutoff and ((g>threshold and partial>threshold and partial<=g) or (g<=threshold and partial==g) or (is_nan(g) and is_nan(partial)))
		if valid_cutoff:cutoff_pass+=1
		var lazy_equal:bool=true
		for threshold in [float(i%11)*0.15,0.0,g,INF]:
			var old:float=R.sample_fast(aa,bb,o,v,ac,av,bv,t,threshold)
			var candidate:float=R.sample_fast(aa,bb,o,v,ac,av,bv,t,threshold,true)
			lazy_equal=lazy_equal and (old==candidate or (is_nan(old) and is_nan(candidate)))
		if lazy_equal:lazy_pass+=1
	for c in cases:
		var legacy:Dictionary=R.sweep(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7])
		var optimized:Dictionary=R.sweep(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],0.0,true)
		var reverse:Dictionary=R.sweep(c[1],c[0],-Vector3(c[2]),-Vector3(c[3]),-Vector3(c[4]),c[6],c[5],c[7])
		var fast_reverse:Dictionary=R.sweep(c[1],c[0],-Vector3(c[2]),-Vector3(c[3]),-Vector3(c[4]),c[6],c[5],c[7],0.0,true)
		if legacy==optimized:sweep_pass+=1
		if reverse==fast_reverse:sweep_pass+=1
		if optimized==R.sweep(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],0.0,true,true):cutoff_sweep_pass+=1
		if fast_reverse==R.sweep(c[1],c[0],-Vector3(c[2]),-Vector3(c[3]),-Vector3(c[4]),c[6],c[5],c[7],0.0,true,true):cutoff_sweep_pass+=1
		if optimized==R.sweep(c[0],c[1],c[2],c[3],c[4],c[5],c[6],c[7],0.0,true,true,true):lazy_sweep_pass+=1
		if fast_reverse==R.sweep(c[1],c[0],-Vector3(c[2]),-Vector3(c[3]),-Vector3(c[4]),c[6],c[5],c[7],0.0,true,true,true):lazy_sweep_pass+=1
	print("HYPER30651_ANGULAR_OPTIMIZATION_FIXTURES "+JSON.stringify({"samples":4096,"sample_pass":sample_pass,"sweeps":2*cases.size(),"sweep_pass":sweep_pass}))
	print("HYPER30651_CUTOFF_OPTIMIZATION_FIXTURES "+JSON.stringify({"cases":4096,"thresholds_per_case":3,"passed":cutoff_pass,"sweeps":2*cases.size(),"sweep_pass":cutoff_sweep_pass}))
	print("HYPER30651_LAZY_AXIS_FIXTURES "+JSON.stringify({"cases":4096,"thresholds_per_case":4,"passed":lazy_pass,"sweeps":2*cases.size(),"sweep_pass":lazy_sweep_pass}))
	var ok:bool=lazy_pass==4096 and lazy_sweep_pass==2*cases.size() and cutoff_pass==4096 and cutoff_sweep_pass==2*cases.size() and sample_pass==4096 and sweep_pass==2*cases.size() and passed==cases.size() and invalid==4 and arbitrary_pass==3
	print("HYPER30651_TRIANGLE_ANGULAR "+JSON.stringify({"status":"PASS" if ok else "FAIL","cases":cases.size(),"passed":passed,"invalid":invalid,"max_bracket_s":max_width,"arbitrary_cases":3,"arbitrary_pass":arbitrary_pass,"max_native_oracle_error_s":max_oracle_error,"failures":failures}))
	quit(0 if ok else 1)
