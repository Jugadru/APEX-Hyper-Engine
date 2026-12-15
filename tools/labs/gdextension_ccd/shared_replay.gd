extends SceneTree
const FACES:int=28928
const GROUPS:int=98
const TOTAL:int=836829184
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_SHARED_FAIL "+s)
    quit(1)
func equal_pairs(got:PackedFloat64Array,expected:PackedFloat64Array)->bool:
    return got.size()==6+expected.size() and got[0]==3 and got[1]==TOTAL and got[2]+got[5]==TOTAL and got[5]*2==expected.size() and got.slice(6)==expected
func run()->void:
    var dir:String=OS.get_environment("APEX_GLOBAL_FIXTURE")
    var mixed_dir:String=OS.get_environment("APEX_MIXED_FIXTURE")
    if dir.is_empty() or mixed_dir.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("fixture");return
    var shared:Object=ClassDB.instantiate("ApexCcdBridge")
    var duplicate:Object=ClassDB.instantiate("ApexCcdBridge")
    if shared==null or duplicate==null or shared.call("shared_mixed_contract_version")!=1:
        fail("contract");return
    var local:=FileAccess.get_file_as_bytes(mixed_dir.path_join("mixed.bin")).to_float64_array()
    var pos:int=4+GROUPS+9*FACES
    if local.size()<pos or local[0]!=3065107 or local[1]!=FACES or local[2]!=GROUPS or local[3]!=3:
        fail("local header");return
    var counts:=local.slice(4,4+GROUPS)
    var coords:=local.slice(4+GROUPS,pos)
    var copied:=coords.duplicate()
    copied.append_array(coords)
    var epoch:int=shared.call("upload_geometry",coords)
    var dep:int=duplicate.call("upload_geometry",copied)
    if epoch<=0 or dep<=0 or shared.call("geometry_count",epoch)!=FACES or duplicate.call("geometry_count",dep)!=2*FACES:
        fail("stored inventory");return
    var states:Array=[]
    for name in ["separated","side","rear"]:
        if pos+1+2*GROUPS*26>local.size():
            fail("local truncation");return
        var n:int=int(local[pos])
        pos+=1
        if n<0 or n>1000000 or pos+2*GROUPS*26+2*n>local.size():
            fail("local count");return
        var a:=local.slice(pos,pos+GROUPS*26)
        var b:=local.slice(pos+GROUPS*26,pos+2*GROUPS*26)
        pos+=2*GROUPS*26
        var expected:=local.slice(pos,pos+2*n)
        pos+=2*n
        states.append({"name":name,"a":a,"b":b,"expected":expected})
    if pos!=local.size():
        fail("local inventory");return
    var a0:PackedFloat64Array=states[0].a
    var b0:PackedFloat64Array=states[0].b
    if not shared.call("configure_shared_mixed_cache",epoch,counts,a0,b0) or not duplicate.call("configure_mixed_cache",dep,counts,counts,a0,b0):
        fail("configuration");return
    var storage:PackedFloat64Array=shared.call("mixed_geometry_storage",epoch)
    var duplicated_storage:PackedFloat64Array=duplicate.call("mixed_geometry_storage",dep)
    if storage.size()!=6 or duplicated_storage.size()!=6 or storage[3]!=72 or storage!=PackedFloat64Array([1,FACES,2*FACES,72,FACES*72,2*FACES*72]) or duplicated_storage!=PackedFloat64Array([0,2*FACES,2*FACES,72,2*FACES*72,2*FACES*72]):
        fail("storage");return
    var local_pairs:int=0
    for i in range(3):
        var a:PackedFloat64Array=states[i].a
        var b:PackedFloat64Array=states[i].b
        var expected:PackedFloat64Array=states[i].expected
        var got:PackedFloat64Array=shared.call("mixed_cached_candidates",epoch,a,b,1000000,2000000)
        var other:PackedFloat64Array=duplicate.call("mixed_cached_candidates",dep,a,b,1000000,2000000)
        var work:int=0 if i==0 else FACES
        var stat:=PackedFloat64Array([0 if i==0 else GROUPS,2*GROUPS if i==0 else GROUPS,work,2*FACES-work])
        if not equal_pairs(got,expected) or got!=other or shared.call("mixed_cache_stats",epoch)!=stat or duplicate.call("mixed_cache_stats",dep)!=stat:
            fail("local parity "+str(i));return
        local_pairs+=int(got[5])
    var still:=PackedFloat64Array([0,0,0,0,0,0,0,0,0,0,0])
    var a_before:PackedFloat64Array=shared.call("global_mixed_bounds",epoch,0,still)
    var b_before:PackedFloat64Array=shared.call("global_mixed_bounds",epoch,1,still)
    var sel:=FileAccess.get_file_as_bytes(mixed_dir.path_join("selective.bin")).to_float64_array()
    if sel.size()<2+GROUPS*26:
        fail("selective fixture");return
    var work_sel:int=int(sel[0])
    var nsel:int=int(sel[1])
    if work_sel<=0 or work_sel>=FACES or nsel<=0 or nsel>1000000 or sel.size()!=2+GROUPS*26+2*nsel:
        fail("selective size");return
    var bsel:=sel.slice(2,2+GROUPS*26)
    var esel:=sel.slice(2+GROUPS*26)
    var selected:PackedFloat64Array=shared.call("mixed_cached_candidates",epoch,a0,bsel,1000000,2000000)
    var reference:PackedFloat64Array=duplicate.call("mixed_cached_candidates",dep,a0,bsel,1000000,2000000)
    if not equal_pairs(selected,esel) or selected!=reference or shared.call("mixed_cache_stats",epoch)!=PackedFloat64Array([3,193,work_sel,2*FACES-work_sel]):
        fail("selective parity");return
    var a_after:PackedFloat64Array=shared.call("global_mixed_bounds",epoch,0,still)
    var b_after:PackedFloat64Array=shared.call("global_mixed_bounds",epoch,1,still)
    if a_before.size()!=6*FACES or b_before.size()!=6*FACES or a_before!=a_after or b_before==b_after or b_after!=duplicate.call("global_mixed_bounds",dep,1,still):
        fail("independent instance state");return
    local_pairs+=nsel
    # Both instances return to the same original local motion; global motion
    # differs independently and the base geometry remains single-copy.
    if not shared.call("configure_shared_mixed_cache",epoch,counts,a0,a0) or not duplicate.call("configure_mixed_cache",dep,counts,counts,a0,a0):
        fail("global local configuration");return
    var global_data:=FileAccess.get_file_as_bytes(dir.path_join("global.bin")).to_float64_array()
    if global_data.size()<3 or global_data[0]!=3065108 or global_data[1]!=FACES or global_data[2]!=3:
        fail("global header");return
    pos=3
    var world_pairs:int=0
    var last_a:=PackedFloat64Array()
    var last_b:=PackedFloat64Array()
    var last_result:=PackedFloat64Array()
    for i in range(3):
        if pos+23>global_data.size():
            fail("global truncation");return
        var a:=global_data.slice(pos,pos+11)
        var b:=global_data.slice(pos+11,pos+22)
        var n:int=int(global_data[pos+22])
        pos+=23
        if n<0 or n>1000000 or pos+12*FACES+2*n>global_data.size():
            fail("global size");return
        pos+=12*FACES
        var expected:=global_data.slice(pos,pos+2*n)
        pos+=2*n
        if i==0 and (not shared.call("configure_world_cache",epoch,a,b) or not duplicate.call("configure_world_cache",dep,a,b)):
            fail("world configuration");return
        var got:PackedFloat64Array=shared.call("world_cached_candidates",epoch,a,b,1000000,2000000)
        var other:PackedFloat64Array=duplicate.call("world_cached_candidates",dep,a,b,1000000,2000000)
        if not equal_pairs(got,expected) or got!=other or shared.call("world_cache_stats",epoch)!=duplicate.call("world_cache_stats",dep):
            fail("global parity "+str(i));return
        if shared.call("world_cached_candidates",epoch,a,b,1000000,2000000)!=got or shared.call("world_cache_stats",epoch)!=PackedFloat64Array([0,2,0,2*FACES]):
            fail("global repeat");return
        world_pairs+=n
        last_a=a;last_b=b;last_result=got
    if pos!=global_data.size() or shared.call("mixed_geometry_storage",epoch)!=storage:
        fail("global inventory");return
    var wrong:=a0.duplicate()
    wrong[0]=4.0
    var bad_counts:=counts.duplicate()
    bad_counts[0]+=1.0
    if shared.call("configure_shared_mixed_cache",epoch,counts,a0,wrong) or shared.call("configure_shared_mixed_cache",epoch,bad_counts,a0,a0):
        fail("invalid config accepted");return
    if shared.call("world_cached_candidates",epoch,last_a,last_b,1000000,2000000)!=last_result or shared.call("mixed_geometry_storage",epoch)!=storage:
        fail("invalid config altered state");return
    # Replacement invalidates both local and global descendants. The other
    # bridge instance remains independent even though it has identical data.
    var next:int=shared.call("upload_geometry",coords)
    if next<=epoch or not shared.call("mixed_geometry_storage",next).is_empty() or not shared.call("mixed_geometry_storage",epoch).is_empty() or not shared.call("world_cache_stats",next).is_empty():
        fail("generation invalidation");return
    if duplicate.call("mixed_geometry_storage",dep)!=duplicated_storage:
        fail("other bridge invalidation");return
    if not shared.call("configure_shared_mixed_cache",next,counts,a0,a0) or not shared.call("clear_geometry",next) or not shared.call("mixed_geometry_storage",next).is_empty():
        fail("clear lifecycle");return
    print("APEX_SHARED "+JSON.stringify({"status":"PASS","stored_triangles":FACES,"logical_triangles":2*FACES,"components":196,"triangle_bytes":int(storage[3]),"stored_payload_bytes":int(storage[4]),"duplicate_payload_bytes":int(storage[5]),"local_cases":4,"local_pairs":local_pairs,"global_cases":3,"global_pairs":world_pairs,"selective_triangles":work_sel,"instance_isolation":true,"atomic_reject":true,"repeat":true,"generation_invalidation":true}))
    quit(0)
