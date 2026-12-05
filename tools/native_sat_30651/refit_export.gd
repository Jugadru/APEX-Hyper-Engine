extends SceneTree
const B=preload("res://experimental/hyper2/contact_triangle_bvh_30651.gd")
func _initialize()->void:
	call_deferred("run")
func boxes(n:int,phase:int,shift:float)->Array:
	var out:Array=[]
	for i in range(n):
		var x:float=float(i%128)*4.0+float((i*17)%11)*phase*0.125+shift
		var y:float=float((i*13)%7)*phase*0.125
		var z:float=float(i/128)*4.0-float((i*7)%13)*phase*0.125
		# Finite guarded box inputs; zero extent also exercises degenerate faces.
		out.append([x-B.GUARD,y-B.GUARD,z-B.GUARD,x+1.0+B.GUARD,y+(0.0 if i%100==0 else 0.2)+B.GUARD,z+1.0+B.GUARD])
	return out
func flatten(node:Dictionary,nodes:Array)->int:
	var i:int=nodes.size()
	nodes.append([])
	var l:int=0;var r:int=0
	if not node.has("ids"):
		l=flatten(node.left,nodes)+1;r=flatten(node.right,nodes)+1
	nodes[i]=[node.box,node.count,l,r,node.get("ids",[])]
	return i
func write_boxes(out:FileAccess,b:Array)->void:
	out.store_double(b.size())
	for box in b:
		for x in box:out.store_double(x)
func write_nodes(out:FileAccess,n:Array)->void:
	out.store_double(n.size())
	for row in n:
		for x in row[0]:out.store_double(x)
		for x in [row[1],row[2],row[3],row[4].size()]:out.store_double(x)
		for id in row[4]:out.store_double(id)
func write_result(out:FileAccess,h:Dictionary)->void:
	for x in [3,h.total,h.culled,h.leaf_checks,h.node_visits,h.pairs.size()]:out.store_double(x)
	for p in h.pairs:
		out.store_double(p.x);out.store_double(p.y)
func run()->void:
	var specs:Array=[[32,37,4,0.15,1],[1,1,1,0.0,0],[7,9,2,100.0,1],[16,16,1,0.4,2],[33,39,8,-0.5,3],[63,64,32,1.0,4],[512,513,4,0.2,3],[28928,28928,4,0.15,1]]
	var out:=FileAccess.open("res://refit.bin",FileAccess.WRITE)
	out.store_double(specs.size())
	var passed:int=0;var pairs:int=0;var total:int=0;var nodes:int=0;var immutable:int=0
	for spec in specs:
		var na:int=spec[0];var nb:int=spec[1];var leaf:int=spec[2];var shift:float=spec[3];var phase:int=spec[4]
		var a0:Array=boxes(na,0,0.0);var b0:Array=boxes(nb,0,0.0)
		var a1:Array=boxes(na,phase,0.0);var b1:Array=boxes(nb,phase,shift)
		var old_a:Dictionary=B.build(a0,B.all_ids(na),leaf);var old_b:Dictionary=B.build(b0,B.all_ids(nb),leaf)
		var before_a:Dictionary=old_a.duplicate(true);var before_b:Dictionary=old_b.duplicate(true)
		var a:Dictionary=B.refit(old_a,a1,leaf);var b:Dictionary=B.refit(old_b,b1,leaf)
		if a.is_empty() or b.is_empty():quit(1);return
		var h:Dictionary=B.traverse(a1,b1,a,b,100000)
		var fresh:Dictionary=B.traverse(a1,b1,B.build(a1,B.all_ids(na),leaf),B.build(b1,B.all_ids(nb),leaf),100000)
		if h.status!="COMPLETE" or fresh.status!="COMPLETE" or h.pairs!=fresh.pairs or h.total!=fresh.total or h.culled!=fresh.culled:quit(1);return
		if old_a!=before_a or old_b!=before_b:quit(1);return
		immutable+=1
		var flat_a:Array=[];var flat_b:Array=[]
		flatten(a,flat_a);flatten(b,flat_b)
		out.store_double(leaf);out.store_double(100000)
		for boxes_value in [a0,b0,a1,b1]:write_boxes(out,boxes_value)
		write_nodes(out,flat_a);write_nodes(out,flat_b)
		write_result(out,h);write_result(out,fresh)
		passed+=1;pairs+=h.pairs.size();total+=int(h.total);nodes+=flat_a.size()+flat_b.size()
	out.close()
	print("APEX_GODOT_REFIT "+JSON.stringify({"cases":specs.size(),"matched":passed,"immutable":immutable,"pairs":pairs,"total":total,"nodes":nodes}))
	quit(0 if passed==8 else 1)
