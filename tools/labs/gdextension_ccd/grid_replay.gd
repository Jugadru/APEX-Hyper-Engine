extends SceneTree
const FACES:int=28928
const GROUPS:int=98
const N:int=24
const PAIRS:int=276
const TOTAL:int=FACES*FACES
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_GRID_FAIL "+s)
    quit(1)
func equal_pairs(got:PackedFloat64Array,expected:PackedFloat64Array,total:int)->bool:
    return got.size()==6+expected.size() and got[0]==3 and got[1]==total and got[2]+got[5]==total and got[5]*2==expected.size() and got.slice(6)==expected
func budget(got:PackedFloat64Array)->bool:
    return got.size()==6 and got[0]==2 and got[1]==0 and got[2]==0 and got[5]==0
func run()->void:
    var m:String=OS.get_environment("APEX_MIXED_FIXTURE")
    var g:String=OS.get_environment("APEX_GRID_FIXTURE")
    if m.is_empty() or g.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("fixture");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("grid_contract_version")!=1:
        fail("contract");return
    var local:=FileAccess.get_file_as_bytes(m.path_join("mixed.bin")).to_float64_array()
    var offset:int=4+GROUPS+9*FACES
    if local.size()<offset+1+26*GROUPS or local[0]!=3065107 or local[1]!=FACES or local[2]!=GROUPS:
        fail("local header");return
    var counts:=local.slice(4,4+GROUPS)
    var coords:=local.slice(4+GROUPS,offset)
    var pose:=local.slice(offset+1,offset+1+26*GROUPS)
    var epoch:int=bridge.call("upload_geometry",coords)
    if epoch<=0 or not bridge.call("grid_vehicle_pairs",epoch,2000000).is_empty():
        fail("unconfigured");return
    var all_local:=PackedFloat64Array()
    for i in range(N):all_local.append_array(pose)
    var data:=FileAccess.get_file_as_bytes(g.path_join("grid.bin")).to_float64_array()
    if data.size()<4 or data[0]!=3065110 or data[1]!=FACES or data[2]!=N or data[3]!=2:
        fail("grid header");return
    var pos:int=4
    var previous:=PackedFloat64Array()
    var total_pairs:int=0
    var total_roots:int=0
    var pair_checks:int=0
    var budget_checks:int=0
    var last_expected:=PackedFloat64Array()
    var last_world:=PackedFloat64Array()
    for name in ["clusters","moved"]:
        if pos+N*11+2>data.size():
            fail("truncated layout");return
        var world:=data.slice(pos,pos+N*11)
        pos+=N*11
        var roots:int=int(data[pos])
        var n:int=int(data[pos+1])
        pos+=2
        if roots<=1 or roots>=PAIRS or n<=0 or n>1000000 or pos+2*roots+4*n+PAIRS>data.size():
            fail("fixture size");return
        var root_expected:=data.slice(pos,pos+2*roots)
        pos+=2*roots
        var expected:=data.slice(pos,pos+2*n)
        pos+=2*n
        var ns:=data.slice(pos,pos+PAIRS)
        pos+=PAIRS
        var pair_expected:=data.slice(pos,pos+2*n)
        pos+=2*n
        if name=="clusters":
            if not bridge.call("configure_fleet",epoch,counts,N,all_local,world):
                fail("configure");return
        else:
            for i in range(N):
                if i!=1 and previous.slice(i*11,(i+1)*11)!=world.slice(i*11,(i+1)*11):
                    fail("unexpected fixture mutation");return
            if not bridge.call("update_fleet_instance",epoch,1,pose,world.slice(11,22)) or bridge.call("fleet_instance_stats",epoch,1)!=PackedFloat64Array([0,0,FACES]):
                fail("root refit");return
        previous=world
        var t:=Time.get_ticks_usec()
        var got_roots:PackedFloat64Array=bridge.call("grid_vehicle_pairs",epoch,2000000)
        var root_us:int=Time.get_ticks_usec()-t
        if not equal_pairs(got_roots,root_expected,PAIRS):
            fail("root parity "+name);return
        t=Time.get_ticks_usec()
        var got:PackedFloat64Array=bridge.call("grid_triangle_candidates",epoch,1000000,2000000)
        var grid_us:int=Time.get_ticks_usec()-t
        if not equal_pairs(got,expected,PAIRS*TOTAL):
            fail("grid parity "+name+" expected="+str(n)+" got="+str(got[5] if got.size()>=6 else -1));return
        if bridge.call("grid_triangle_candidates",epoch,n,int(got[4]))!=got or bridge.call("grid_vehicle_pairs",epoch,2000000)!=got_roots:
            fail("exact budget or repeat");return
        var p:int=0
        var k:int=0
        var first_nonempty:int=0
        t=Time.get_ticks_usec()
        for i in range(N):
            for j in range(i+1,N):
                var num:int=int(ns[k])
                k+=1
                if num<0 or p+2*num>pair_expected.size():
                    fail("pair fixture");return
                if num>0 and first_nonempty==0:first_nonempty=num
                var each:PackedFloat64Array=bridge.call("fleet_pair_candidates",epoch,i,j,1000000,2000000)
                if not equal_pairs(each,pair_expected.slice(p,p+2*num),TOTAL):
                    fail("pair parity "+str(i)+" "+str(j));return
                p+=2*num
                pair_checks+=1
        var pair_us:int=Time.get_ticks_usec()-t
        if p!=pair_expected.size() or k!=PAIRS or first_nonempty<=0 or first_nonempty>=n:
            fail("pair accounting");return
        if not budget(bridge.call("grid_vehicle_pairs",epoch,1)) or not budget(bridge.call("grid_triangle_candidates",epoch,first_nonempty,2000000)) or not budget(bridge.call("grid_triangle_candidates",epoch,n,int(got[4])-1)):
            fail("shared budget");return
        budget_checks+=3
        if bridge.call("grid_triangle_candidates",epoch,1000000,2000000)!=got:
            fail("budget retry");return
        total_pairs+=n
        total_roots+=roots
        last_expected=got
        last_world=world
        print("APEX_GRID_CASE "+JSON.stringify({"name":name,"vehicle_pairs":roots,"triangle_pairs":n,"total":PAIRS*TOTAL,"culled":int(got[2]),"visits":int(got[4]),"root_visits":int(got_roots[4]),"root_us":root_us,"grid_us":grid_us,"pair_us":pair_us}))
    if pos!=data.size() or pair_checks!=552:
        fail("fixture accounting");return
    var invalid:=last_world.slice(11,22)
    invalid[1]=2.0
    if bridge.call("update_fleet_instance",epoch,1,pose,invalid) or bridge.call("configure_fleet",epoch,counts,N,all_local,last_world.slice(0,11)):
        fail("invalid mutation");return
    if bridge.call("grid_triangle_candidates",epoch,1000000,2000000)!=last_expected:
        fail("atomic preservation");return
    if not bridge.call("grid_triangle_candidates",epoch,0,2000000).is_empty() or not bridge.call("grid_vehicle_pairs",epoch,0).is_empty():
        fail("invalid budgets");return
    var next:int=bridge.call("upload_geometry",coords)
    if next<=epoch or not bridge.call("grid_vehicle_pairs",epoch,2000000).is_empty() or not bridge.call("grid_triangle_candidates",next,1000000,2000000).is_empty():
        fail("generation invalidation");return
    if not bridge.call("configure_fleet",next,counts,2,all_local.slice(0,52*GROUPS),last_world.slice(0,22)) or not bridge.call("clear_geometry",next) or not bridge.call("grid_vehicle_pairs",next,2000000).is_empty():
        fail("clear lifecycle");return
    print("APEX_GRID "+JSON.stringify({"status":"PASS","cases":2,"instances":N,"triangles":N*FACES,"components":N*GROUPS,"pair_checks":pair_checks,"vehicle_pairs":total_roots,"triangle_pairs":total_pairs,"budget_checks":budget_checks,"repeat":true,"root_refit":true,"atomic_reject":true,"generation_invalidation":true}))
    quit(0)
