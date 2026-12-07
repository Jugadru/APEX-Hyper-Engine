extends SceneTree
const R=preload("res://experimental/hyper2/contact_triangle_refine_30651.gd")
func _initialize()->void:
	var z:=Vector3.ZERO
	var a:=PackedVector3Array([z,Vector3.RIGHT*2,Vector3.UP*2])
	var passed:int=0
	if R.separate(a,a,Vector3(0,0,5e-8),z,z,z,z,0.2).status=="NO_CONTACT":passed+=1
	if R.separate(a,a,z,z,z,z,z,0.0).status=="UNRESOLVED":passed+=1
	if R.separate(a,a,Vector3.BACK,Vector3(0,0,-10),z,z,z,0.2).status=="UNRESOLVED":passed+=1
	if R.separate(a,a,Vector3.BACK,z,z,Vector3.RIGHT,z,0.2).status=="UNRESOLVED":passed+=1
	if R.separate(a,a,Vector3.BACK,z,z,z,z,0.2,0).status=="UNRESOLVED":passed+=1
	if R.separate(a,a,Vector3.BACK,z,Vector3.RIGHT,z,z,0.2).status=="UNRESOLVED":passed+=1
	print("REFINE_NATIVE ",passed,"/6")
	quit(0 if passed==6 else 1)
