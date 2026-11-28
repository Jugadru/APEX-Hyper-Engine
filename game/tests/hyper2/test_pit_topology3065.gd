extends SceneTree
const P=preload("res://experimental/hyper2/pit_topology_3065.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func run()->void:
	var main:Array=[Vector2i(0,0),Vector2i(1000000,0)]
	var pit:Array=[Vector2i(100000,0),Vector2i(130000,20000),Vector2i(770000,20000),Vector2i(800000,0)]
	var slots:Dictionary={"A":200000,"B":400000}
	var net:Dictionary=P.topology(main,pit,100000,800000,slots)
	ck(not net.is_empty(),"explicit separated route")
	if net.is_empty():quit(1);return
	ck(P.topology(main,pit,90000,800000,slots).is_empty(),"wrong entry anchor rejected")
	ck(P.topology(main,pit,100000,810000,slots).is_empty(),"wrong exit anchor rejected")
	ck(P.topology(main,pit,100000,800000,{"A":200000,"B":201000}).is_empty(),"overlapping garage stations rejected")
	ck(P.topology(main,[Vector2i(100000,0),Vector2i(130000,20000),Vector2i(770000,-20000),Vector2i(800000,0)],100000,800000,slots).is_empty(),"pit path crossing racing line rejected")
	ck(P.topology(main,[Vector2i(100000,0),Vector2i(130000,3000),Vector2i(770000,3000),Vector2i(800000,0)],100000,800000,slots).is_empty(),"insufficient geometric separation rejected")
	var x:Dictionary=P.actor("main",100000,20000)
	var entry:Vector2=P.world_position(net,x)
	ck(P.enter_pit(net,x) and x.route=="pit" and x.s_mm==0,"explicit route switch at entry")
	ck(P.world_position(net,x)==entry,"continuous entry position")
	var wrong:Dictionary=P.actor("main",100001,20000)
	ck(not P.enter_pit(net,wrong),"cannot enter from arbitrary track coordinate")
	x.s_mm=250000
	var projection:int=P.sporting_projection(net,x)
	var on_track:Dictionary=P.actor("main",projection,30000)
	ck(P.world_position(net,x).distance_to(P.world_position(net,on_track))>=20000,"equal sporting progress does not mean physical overlap")
	var prev:int=projection
	P.advance(net,x)
	ck(int(x.s_mm)==254000 and P.sporting_projection(net,x)>prev,"physical pit movement and monotonic sporting projection")
	x.speed_mm_s=90000;var s:int=int(x.s_mm);P.advance(net,x)
	ck(int(x.speed_mm_s)==P.PIT_LIMIT_MM_S and int(x.s_mm)-s==5555,"separate pit speed limit")
	x.s_mm=int(net.pit.length_mm)-4000;x.speed_mm_s=20000;x.remainder=0
	P.advance(net,x)
	ck(x.route=="main" and x.s_mm==800000 and P.world_position(net,x)==Vector2(800000,0),"continuous exit at distinct downstream point")
	var residual:Dictionary=P.actor("pit",int(net.pit.length_mm)-1000,20000)
	P.advance(net,residual)
	ck(residual.route=="main" and residual.s_mm==803000,"preserve residual distance after merge")
	var track_actor:Dictionary={"id":2,"route":"main","s_mm":200000,"speed_mm_s":80000}
	var pit_actor:Dictionary={"id":3,"route":"pit","s_mm":170000,"speed_mm_s":20000}
	var clear:Dictionary=P.garage_release(net,"A",[track_actor],1,2000)
	ck(clear.safe and P.release_evidence(clear,true)=="SAFE_RELEASE","main traffic does not block garage release")
	var conflict:Dictionary=P.garage_release(net,"A",[track_actor,pit_actor],1,2000)
	ck(not conflict.safe and conflict.conflicts==[3],"moving pit lane car creates causal release conflict")
	ck(P.release_evidence(conflict,false)=="PREVENTED_RELEASE","prevented release is not actual offence")
	ck(P.release_evidence(conflict,true)=="UNSAFE_RELEASE","committed conflicting release is evidence")
	pit_actor.s_mm=220000
	ck(P.garage_release(net,"A",[pit_actor],1,2000).safe,"passed pit car no longer blocks")
	pit_actor.s_mm=200000;pit_actor.speed_mm_s=0
	ck(not P.garage_release(net,"A",[pit_actor],1,2000).safe,"stationary obstruction blocks")
	ck(P.release_evidence(P.garage_release(net,"UNKNOWN",[],1,2000),true)=="INVALID_GEOMETRY","missing garage geometry not classified as offence")
	var closed_main:Array=[Vector2i(0,0),Vector2i(1000000,0),Vector2i(1000000,1000000),Vector2i(0,1000000),Vector2i(0,0)]
	var wrap_pit:Array=[Vector2i(0,200000),Vector2i(-20000,200000),Vector2i(-20000,-20000),Vector2i(200000,-20000),Vector2i(200000,0)]
	var wrap:Dictionary=P.topology(closed_main,wrap_pit,3800000,4200000,{"A":200000})
	ck(not wrap.is_empty(),"pit path across start finish")
	if not wrap.is_empty():
		var w:Dictionary=P.actor("main",7800000,20000)
		ck(P.enter_pit(wrap,w) and P.sporting_projection(wrap,w)==7800000,"entry preserves absolute lap base")
		w.s_mm=int(wrap.pit.length_mm)-4000
		ck(P.sporting_projection(wrap,w)>8000000,"pit route crosses timing line without reversing")
		P.advance(wrap,w)
		ck(w.s_mm==8200000 and P.world_position(wrap,w)==Vector2(200000,0),"exit preserves next lap and exact endpoint")
	print("HYPER3065_PIT_TOPOLOGY "+JSON.stringify({"checks":checks,"failures":failures,"status":"PASS" if failures.is_empty() else "FAIL","scope":"isolated_synthetic_geometry","pit_length_mm":net.pit.length_mm}))
	quit(0 if failures.is_empty() else 1)
