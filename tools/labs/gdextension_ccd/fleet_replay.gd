extends SceneTree
const FACES:int=28928
const GROUPS:int=98
const STRIDE:int=26*GROUPS
const TOTAL:int=836829184
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_FLEET_FAIL "+s)
    quit(1)
func equal_pairs(got:PackedFloat64Array,expected:PackedFloat64Array)->bool:
    return got.size()==6+expected.size() and got[0]==3 and got[1]==TOTAL and got[2]+got[5]==TOTAL and got[5]*2==expected.size() and got.slice(6)==expected
func stationary(x:float=0.0,z:float=0.0)->PackedFloat64Array:
    return PackedFloat64Array([0,0,x,0,z,x,0,z,x,0,z])
func run()->void:
    var m:String=OS.get_environment("APEX_MIXED_FIXTURE")
    var g:String=OS.get_environment("APEX_GLOBAL_FIXTURE")
    var f:String=OS.get_environment("APEX_FLEET_FIXTURE")
    if m.is_empty() or g.is_empty() or f.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("fixture");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("fleet_contract_version")!=1:
        fail("contract");return
    var local:=FileAccess.get_file_as_bytes(m.path_join("mixed.bin")).to_float64_array()
    var pos:int=4+GROUPS+9*FACES
    if local.size()<pos or local[0]!=3065107 or local[1]!=FACES or local[2]!=GROUPS or local[3]!=3:
        fail("local header");return
    var counts:=local.slice(4,4+GROUPS)
    var coords:=local.slice(4+GROUPS,pos)
    var epoch:int=bridge.call("upload_geometry",coords)
    if epoch<=0 or bridge.call("geometry_count",epoch)!=FACES or not bridge.call("fleet_storage",epoch).is_empty():
        fail("geometry");return
    var a0:=PackedFloat64Array()
    var rear_local:=PackedFloat64Array()
    for i in range(3):
        if pos+1+2*STRIDE>local.size():
            fail("local truncation");return
        var n:int=int(local[pos])
        pos+=1
        if n<0 or n>1000000 or pos+2*STRIDE+2*n>local.size():
            fail("local count");return
        var a:=local.slice(pos,pos+STRIDE)
        var b:=local.slice(pos+STRIDE,pos+2*STRIDE)
        pos+=2*STRIDE+2*n
        if i==0:a0=a
        if i==2:rear_local=b
    if pos!=local.size():
        fail("local inventory");return
    var sel:=FileAccess.get_file_as_bytes(m.path_join("selective.bin")).to_float64_array()
    if sel.size()<2+STRIDE:
        fail("selective fixture");return
    var bsel:=sel.slice(2,2+STRIDE)
    var global_data:=FileAccess.get_file_as_bytes(g.path_join("global.bin")).to_float64_array()
    if global_data.size()<3 or global_data[0]!=3065108 or global_data[1]!=FACES or global_data[2]!=3:
        fail("global header");return
    var states:Array=[]
    pos=3
    for i in range(3):
        if pos+23>global_data.size():
            fail("global truncation");return
        var a:=global_data.slice(pos,pos+11)
        var b:=global_data.slice(pos+11,pos+22)
        var n:int=int(global_data[pos+22])
        pos+=23
        if n<0 or n>1000000 or pos+12*FACES+2*n>global_data.size():
            fail("global count");return
        pos+=12*FACES
        var expected:=global_data.slice(pos,pos+2*n)
        pos+=2*n
        states.append({"a":a,"b":b,"expected":expected})
    var oracle:=FileAccess.get_file_as_bytes(f.path_join("fleet.bin")).to_float64_array()
    if pos!=global_data.size() or oracle.size()<5 or oracle[0]!=3065109 or oracle[1]!=FACES:
        fail("oracle header");return
    var nr:int=int(oracle[2])
    var ns:int=int(oracle[3])
    var work:int=int(oracle[4])
    if nr<=0 or ns<=0 or nr>1000000 or ns>1000000 or work<=0 or work>=FACES or work!=int(sel[0]) or oracle.size()!=5+2*(nr+ns):
        fail("oracle count");return
    var expected_rear:=oracle.slice(5,5+2*nr)
    var expected_selective:=oracle.slice(5+2*nr)
    var all_local:=PackedFloat64Array()
    var all_world:=PackedFloat64Array()
    var al:PackedFloat64Array=states[1].a
    var bl:PackedFloat64Array=states[1].b
    var el:PackedFloat64Array=states[1].expected
    var ar:PackedFloat64Array=states[2].a
    var br:PackedFloat64Array=states[2].b
    var er:PackedFloat64Array=states[2].expected
    var initial:=PackedFloat64Array([GROUPS,FACES,FACES])
    var pair_checks:int=0
    var last_storage:=PackedFloat64Array()
    for size in [2,8,16,24]:
        all_local=PackedFloat64Array()
        all_world=PackedFloat64Array()
        for i in range(size):
            all_local.append_array(a0)
            all_world.append_array(al if i==0 else bl if i==1 else stationary(8.0*(i-1)))
        var t:=Time.get_ticks_usec()
        if not bridge.call("configure_fleet",epoch,counts,size,all_local,all_world):
            fail("configuration "+str(size));return
        var build_us:int=Time.get_ticks_usec()-t
        last_storage=bridge.call("fleet_storage",epoch)
        if last_storage!=PackedFloat64Array([size,FACES,size*FACES,size*GROUPS,72,FACES*72,size*FACES*72]):
            fail("storage "+str(size));return
        var n_pairs:int=0
        var candidates:int=0
        t=Time.get_ticks_usec()
        for i in range(size):
            if bridge.call("fleet_instance_stats",epoch,i)!=initial:
                fail("initial stats");return
            for j in range(i+1,size):
                var expected:PackedFloat64Array=el if i==0 and j==1 else PackedFloat64Array()
                var got:PackedFloat64Array=bridge.call("fleet_pair_candidates",epoch,i,j,1000000,2000000)
                if not equal_pairs(got,expected):
                    fail("pair parity "+str(size)+" "+str(i)+" "+str(j));return
                n_pairs+=1
                candidates+=int(got[5])
        var query_us:int=Time.get_ticks_usec()-t
        if n_pairs!=size*(size-1)/2:
            fail("pair accounting");return
        pair_checks+=n_pairs
        print("APEX_FLEET_SCALE "+JSON.stringify({"instances":size,"stored_triangles":FACES,"logical_triangles":size*FACES,"components":size*GROUPS,"stored_payload_bytes":FACES*72,"duplicated_payload_bytes":size*FACES*72,"pair_checks":n_pairs,"candidates":candidates,"build_us":build_us,"query_us":query_us}))
    if pair_checks!=425:
        fail("all scales");return
    # Move both leading vehicles in world space only, preserving all locals.
    if not bridge.call("update_fleet_instance",epoch,0,a0,ar) or not bridge.call("update_fleet_instance",epoch,1,a0,br):
        fail("global update");return
    for i in [0,1]:
        if bridge.call("fleet_instance_stats",epoch,i)!=PackedFloat64Array([0,0,FACES]):
            fail("global-only stats");return
    if not equal_pairs(bridge.call("fleet_pair_candidates",epoch,0,1,1000000,2000000),er):
        fail("rear parity");return
    var other_checks:int=0
    for i in range(24):
        for j in range(i+1,24):
            if i==0 and j==1:continue
            if not equal_pairs(bridge.call("fleet_pair_candidates",epoch,i,j,1000000,2000000),PackedFloat64Array()):
                fail("rear isolation");return
            other_checks+=1
    if not bridge.call("update_fleet_instance",epoch,0,a0,stationary()) or not bridge.call("update_fleet_instance",epoch,1,rear_local,stationary()):
        fail("local rear");return
    if bridge.call("fleet_instance_stats",epoch,1)!=PackedFloat64Array([GROUPS,FACES,FACES]) or not equal_pairs(bridge.call("fleet_pair_candidates",epoch,0,1,1000000,2000000),expected_rear):
        fail("local rear parity");return
    var t:=Time.get_ticks_usec()
    if not bridge.call("update_fleet_instance",epoch,1,bsel,stationary()):
        fail("selective update");return
    var selective_us:int=Time.get_ticks_usec()-t
    if bridge.call("fleet_instance_stats",epoch,1)!=PackedFloat64Array([3,work,FACES]):
        fail("selective work");return
    var got:PackedFloat64Array=bridge.call("fleet_pair_candidates",epoch,0,1,1000000,2000000)
    if not equal_pairs(got,expected_selective):
        fail("selective parity");return
    var before:PackedFloat64Array=bridge.call("fleet_instance_stats",epoch,1)
    var wrong:=bsel.duplicate()
    wrong[0]=4.0
    var invalid_world:=stationary()
    invalid_world[1]=2.0
    if bridge.call("update_fleet_instance",epoch,1,wrong,stationary()) or bridge.call("update_fleet_instance",epoch,1,rear_local,invalid_world) or bridge.call("update_fleet_instance",epoch,24,a0,stationary()) or bridge.call("fleet_instance_stats",epoch,1)!=before:
        fail("atomic invalid update");return
    if bridge.call("configure_fleet",epoch,counts,25,all_local,all_world) or bridge.call("configure_fleet",epoch,counts,24,all_local.slice(0,all_local.size()-1),all_world) or bridge.call("fleet_storage",epoch)!=last_storage:
        fail("atomic invalid configuration");return
    for indices in [[1,0],[0,0],[-1,1],[0,24]]:
        if not bridge.call("fleet_pair_candidates",epoch,indices[0],indices[1],1000000,2000000).is_empty():
            fail("invalid pair");return
    for limits in [[1,2000000],[1000000,1]]:
        var limited:PackedFloat64Array=bridge.call("fleet_pair_candidates",epoch,0,1,limits[0],limits[1])
        if limited.size()!=6 or limited[0]!=2 or limited[5]!=0:
            fail("budget");return
    if bridge.call("fleet_pair_candidates",epoch,0,1,1000000,2000000)!=got or bridge.call("fleet_instance_stats",epoch,1)!=before:
        fail("repeat or budget state");return
    if not bridge.call("update_fleet_instance",epoch,1,bsel,stationary()) or bridge.call("fleet_instance_stats",epoch,1)!=PackedFloat64Array([0,0,0]):
        fail("identical motion work");return
    for i in range(24):
        if i>=2 and bridge.call("fleet_instance_stats",epoch,i)!=initial:
            fail("unmodified instance stats");return
        for j in range(i+1,24):
            if i==0 and j==1:continue
            if not equal_pairs(bridge.call("fleet_pair_candidates",epoch,i,j,1000000,2000000),PackedFloat64Array()):
                fail("selective isolation");return
            other_checks+=1
    var next:int=bridge.call("upload_geometry",coords)
    if next<=epoch or not bridge.call("fleet_storage",epoch).is_empty() or not bridge.call("fleet_storage",next).is_empty() or not bridge.call("fleet_pair_candidates",next,0,1,1000000,2000000).is_empty():
        fail("generation invalidation");return
    if not bridge.call("configure_fleet",next,counts,2,all_local.slice(0,2*STRIDE),all_world.slice(0,22)) or not bridge.call("clear_geometry",next) or not bridge.call("fleet_storage",next).is_empty():
        fail("clear lifecycle");return
    print("APEX_FLEET "+JSON.stringify({"status":"PASS","scales":[2,8,16,24],"pair_checks":pair_checks,"additional_isolation_checks":other_checks,"stored_triangles":FACES,"logical_triangles":24*FACES,"components":24*GROUPS,"stored_payload_bytes":FACES*72,"duplicated_payload_bytes":24*FACES*72,"rear_local_pairs":nr,"selective_pairs":ns,"selective_triangles":work,"selective_us":selective_us,"repeat_work":0,"instance_isolation":true,"atomic_reject":true,"budget_retry":true,"generation_invalidation":true}))
    quit(0)
