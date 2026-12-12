extends SceneTree
const FACES:int=28928
const GROUPS:int=98
const TOTAL:int=836829184
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_MIXED_CACHE_FAIL "+s)
    quit(1)
func equal_pairs(got:PackedFloat64Array,expected:PackedFloat64Array)->bool:
    return got.size()==6+expected.size() and got[0]==3 and got[1]==TOTAL and got[2]+got[5]==TOTAL and got[5]*2==expected.size() and got.slice(6)==expected
func run()->void:
    var dir:String=OS.get_environment("APEX_MIXED_FIXTURE")
    if dir.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("missing fixture");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("mixed_cache_contract_version")!=1:
        fail("contract");return
    var data:=FileAccess.get_file_as_bytes(dir.path_join("mixed.bin")).to_float64_array()
    var pos:int=4+GROUPS+9*FACES
    if data.size()<pos or data[0]!=3065107 or data[1]!=FACES or data[2]!=GROUPS or data[3]!=3:
        fail("header");return
    var counts:=data.slice(4,4+GROUPS)
    var coords:=data.slice(4+GROUPS,pos)
    coords.append_array(coords.duplicate())
    var epoch:int=bridge.call("upload_geometry",coords)
    if epoch<=0 or bridge.call("geometry_count",epoch)!=2*FACES or not bridge.call("mixed_cache_stats",epoch).is_empty():
        fail("upload");return
    var states:Array=[]
    for name in ["separated","side","rear"]:
        if pos+1+2*GROUPS*26>data.size():
            fail("truncated");return
        var n:int=int(data[pos])
        pos+=1
        if n<0 or n>1000000 or pos+2*GROUPS*26+2*n>data.size():
            fail("count");return
        var a:=data.slice(pos,pos+GROUPS*26)
        var b:=data.slice(pos+GROUPS*26,pos+2*GROUPS*26)
        pos+=2*GROUPS*26
        var expected:=data.slice(pos,pos+2*n)
        pos+=2*n
        states.append({"name":name,"a":a,"b":b,"expected":expected})
    var sel:=FileAccess.get_file_as_bytes(dir.path_join("selective.bin")).to_float64_array()
    if pos!=data.size() or sel.size()<2+GROUPS*26:
        fail("fixture");return
    var computed:int=int(sel[0])
    var nsel:int=int(sel[1])
    if computed<=0 or computed>=FACES or nsel<=0 or nsel>1000000 or sel.size()!=2+GROUPS*26+2*nsel:
        fail("selective header");return
    var a0:PackedFloat64Array=states[0].a
    var b0:PackedFloat64Array=states[0].b
    var bsel:=sel.slice(2,2+GROUPS*26)
    var esel:=sel.slice(2+GROUPS*26)
    var t:=Time.get_ticks_usec()
    if not bridge.call("configure_mixed_cache",epoch,counts,counts,a0,b0):
        fail("configure");return
    var build_us:int=Time.get_ticks_usec()-t
    if bridge.call("mixed_cache_stats",epoch)!=PackedFloat64Array([196,0,57856,0]):
        fail("initial stats");return
    var all_pairs:int=0
    for i in range(4):
        var name:String=states[i].name if i<3 else "selective"
        var a:PackedFloat64Array=states[i].a if i<3 else a0
        var b:PackedFloat64Array=states[i].b if i<3 else bsel
        var expected:PackedFloat64Array=states[i].expected if i<3 else esel
        var changed:int=0 if i==0 else (98 if i<3 else 3)
        var work:int=0 if i==0 else (FACES if i<3 else computed)
        t=Time.get_ticks_usec()
        var got:PackedFloat64Array=bridge.call("mixed_cached_candidates",epoch,a,b,1000000,2000000)
        var query_us:int=Time.get_ticks_usec()-t
        if not equal_pairs(got,expected) or bridge.call("mixed_cache_stats",epoch)!=PackedFloat64Array([changed,196-changed,work,2*FACES-work]):
            fail("candidate or work "+name);return
        t=Time.get_ticks_usec()
        var repeated:PackedFloat64Array=bridge.call("mixed_cached_candidates",epoch,a,b,1000000,2000000)
        var repeat_us:int=Time.get_ticks_usec()-t
        if repeated!=got or bridge.call("mixed_cache_stats",epoch)!=PackedFloat64Array([0,196,0,57856]):
            fail("repeat "+name);return
        var transient:PackedFloat64Array=bridge.call("mixed_motion_candidates",epoch,counts,counts,a,b,1000000,2000000)
        if not equal_pairs(transient,expected):
            fail("transient comparison "+name);return
        all_pairs+=int(got[5])
        print("APEX_MIXED_CACHE_CASE "+JSON.stringify({"name":name,"pairs":int(got[5]),"computed_components":changed,"computed_triangles":work,"reused_triangles":2*FACES-work,"query_us":query_us,"repeat_us":repeat_us}))
    var before:PackedFloat64Array=bridge.call("mixed_cache_stats",epoch)
    var altered:=a0.duplicate()
    altered[10]+=.125
    var wrong_type:=bsel.duplicate()
    wrong_type[0]=4.0
    var invalid:=bsel.duplicate()
    invalid[10]=NAN
    for bad in [wrong_type,invalid,bsel.slice(0,bsel.size()-1)]:
        if not bridge.call("mixed_cached_candidates",epoch,altered,bad,1000000,2000000).is_empty() or bridge.call("mixed_cache_stats",epoch)!=before:
            fail("atomic reject");return
    var bad_counts:=counts.duplicate()
    bad_counts[0]=0.0
    if bridge.call("configure_mixed_cache",epoch,counts,bad_counts,a0,bsel) or bridge.call("mixed_cache_stats",epoch)!=before:
        fail("configuration reject");return
    if not equal_pairs(bridge.call("mixed_cached_candidates",epoch,a0,bsel,1000000,2000000),esel) or bridge.call("mixed_cache_stats",epoch)!=before:
        fail("state preservation");return
    var rear:PackedFloat64Array=states[2].b
    var erear:PackedFloat64Array=states[2].expected
    var limited:PackedFloat64Array=bridge.call("mixed_cached_candidates",epoch,a0,rear,1,2000000)
    if limited.size()!=6 or limited[0]!=2 or limited[5]!=0 or bridge.call("mixed_cache_stats",epoch)!=PackedFloat64Array([3,193,computed,57856-computed]):
        fail("budget publish");return
    if not equal_pairs(bridge.call("mixed_cached_candidates",epoch,a0,rear,1000000,2000000),erear) or bridge.call("mixed_cache_stats",epoch)!=before:
        fail("budget retry");return
    var next:int=bridge.call("upload_geometry",coords)
    if next<=epoch or not bridge.call("mixed_cache_stats",epoch).is_empty() or not bridge.call("mixed_cache_stats",next).is_empty() or not bridge.call("mixed_cached_candidates",next,a0,rear,1000000,2000000).is_empty():
        fail("generation invalidation");return
    if not bridge.call("configure_mixed_cache",next,counts,counts,a0,b0) or not bridge.call("clear_geometry",next) or not bridge.call("mixed_cache_stats",next).is_empty():
        fail("clear lifecycle");return
    print("APEX_MIXED_CACHE "+JSON.stringify({"status":"PASS","cases":4,"triangles":57856,"components":196,"pairs":all_pairs,"selective_components":3,"selective_triangles":computed,"selective_reused":57856-computed,"build_us":build_us,"repeat_computed":0,"atomic_reject":true,"budget_retry":true,"generation_invalidation":true}))
    quit(0)
