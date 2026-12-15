extends SceneTree
const FACES:int=28928
const GROUPS:int=98
const TOTAL:int=836829184
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_WORLD_CACHE_FAIL "+s)
    quit(1)
func equal_pairs(got:PackedFloat64Array,expected:PackedFloat64Array)->bool:
    return got.size()==6+expected.size() and got[0]==3 and got[1]==TOTAL and got[2]+got[5]==TOTAL and got[5]*2==expected.size() and got.slice(6)==expected
func run()->void:
    var dir:String=OS.get_environment("APEX_GLOBAL_FIXTURE")
    var mixed_dir:String=OS.get_environment("APEX_MIXED_FIXTURE")
    if dir.is_empty() or mixed_dir.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("fixture");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("world_cache_contract_version")!=1:
        fail("contract");return
    var local:=FileAccess.get_file_as_bytes(mixed_dir.path_join("mixed.bin")).to_float64_array()
    var p:int=4+GROUPS+9*FACES
    if local.size()<p+1+GROUPS*26 or local[0]!=3065107 or local[1]!=FACES or local[2]!=GROUPS:
        fail("local header");return
    var counts:=local.slice(4,4+GROUPS)
    var coords:=local.slice(4+GROUPS,p)
    coords.append_array(coords.duplicate())
    var motion:=local.slice(p+1,p+1+GROUPS*26)
    var epoch:int=bridge.call("upload_geometry",coords)
    if epoch<=0 or not bridge.call("configure_mixed_cache",epoch,counts,counts,motion,motion):
        fail("local configuration");return
    var local_stats:PackedFloat64Array=bridge.call("mixed_cache_stats",epoch)
    if local_stats!=PackedFloat64Array([196,0,57856,0]) or not bridge.call("world_cache_stats",epoch).is_empty():
        fail("initial state");return
    var data:=FileAccess.get_file_as_bytes(dir.path_join("global.bin")).to_float64_array()
    if data.size()<3 or data[0]!=3065108 or data[1]!=FACES or data[2]!=3:
        fail("global header");return
    var pos:int=3
    var states:Array=[]
    for name in ["separated","lateral","rear"]:
        if pos+23>data.size():
            fail("truncated motion");return
        var a:=data.slice(pos,pos+11)
        var b:=data.slice(pos+11,pos+22)
        var n:int=int(data[pos+22])
        pos+=23
        if n<0 or n>1000000 or pos+12*FACES+2*n>data.size():
            fail("count");return
        pos+=12*FACES
        var expected:=data.slice(pos,pos+2*n)
        pos+=2*n
        states.append({"name":name,"a":a,"b":b,"expected":expected})
    if pos!=data.size():
        fail("inventory");return
    var a0:PackedFloat64Array=states[0].a
    var b0:PackedFloat64Array=states[0].b
    var t:=Time.get_ticks_usec()
    if not bridge.call("configure_world_cache",epoch,a0,b0):
        fail("world configuration");return
    var build_us:int=Time.get_ticks_usec()-t
    if bridge.call("world_cache_stats",epoch)!=PackedFloat64Array([2,0,57856,0]):
        fail("build stats");return
    var all_pairs:int=0
    var reuse:=PackedFloat64Array([0,2,0,57856])
    for i in range(3):
        var a:PackedFloat64Array=states[i].a
        var b:PackedFloat64Array=states[i].b
        var expected:PackedFloat64Array=states[i].expected
        var changed:int=i
        var work:int=changed*FACES
        t=Time.get_ticks_usec()
        var got:PackedFloat64Array=bridge.call("world_cached_candidates",epoch,a,b,1000000,2000000)
        var query_us:int=Time.get_ticks_usec()-t
        if not equal_pairs(got,expected) or bridge.call("world_cache_stats",epoch)!=PackedFloat64Array([changed,2-changed,work,57856-work]):
            fail("candidate/work "+str(i));return
        t=Time.get_ticks_usec()
        var repeated:PackedFloat64Array=bridge.call("world_cached_candidates",epoch,a,b,1000000,2000000)
        var repeat_us:int=Time.get_ticks_usec()-t
        if repeated!=got or bridge.call("world_cache_stats",epoch)!=reuse:
            fail("repeat");return
        if not equal_pairs(bridge.call("global_mixed_candidates",epoch,a,b,1000000,2000000),expected) or bridge.call("mixed_cache_stats",epoch)!=local_stats:
            fail("transient parity or local mutation");return
        all_pairs+=int(got[5])
        print("APEX_WORLD_CACHE_CASE "+JSON.stringify({"name":states[i].name,"pairs":int(got[5]),"transformed_sides":changed,"transformed_triangles":work,"reused_triangles":57856-work,"query_us":query_us,"repeat_us":repeat_us}))
    var ar:PackedFloat64Array=states[2].a
    var br:PackedFloat64Array=states[2].b
    var er:PackedFloat64Array=states[2].expected
    var bad:=br.duplicate()
    bad[1]=2.0
    if not bridge.call("world_cached_candidates",epoch,a0,bad,1000000,2000000).is_empty() or bridge.call("world_cache_stats",epoch)!=reuse:
        fail("atomic invalid query");return
    if bridge.call("configure_world_cache",epoch,a0,bad) or not equal_pairs(bridge.call("world_cached_candidates",epoch,ar,br,1000000,2000000),er) or bridge.call("world_cache_stats",epoch)!=reuse:
        fail("atomic invalid configuration");return
    var al:PackedFloat64Array=states[1].a
    var bl:PackedFloat64Array=states[1].b
    var el:PackedFloat64Array=states[1].expected
    var limited:PackedFloat64Array=bridge.call("world_cached_candidates",epoch,al,bl,1,2000000)
    if limited.size()!=6 or limited[0]!=2 or limited[5]!=0 or bridge.call("world_cache_stats",epoch)!=PackedFloat64Array([2,0,57856,0]):
        fail("budget publish");return
    if not equal_pairs(bridge.call("world_cached_candidates",epoch,al,bl,1000000,2000000),el) or bridge.call("world_cache_stats",epoch)!=reuse:
        fail("budget retry");return
    # Invalid local update must preserve world; exact local repeat also.
    var altered:=motion.duplicate()
    altered[10]+=.125
    var invalid:=motion.duplicate()
    invalid[10]=NAN
    if not bridge.call("mixed_cached_candidates",epoch,altered,invalid,1,1).is_empty() or bridge.call("world_cache_stats",epoch)!=reuse:
        fail("invalid local preserved");return
    limited=bridge.call("mixed_cached_candidates",epoch,motion,motion,1,1)
    if limited.size()!=6 or limited[0]!=2 or bridge.call("world_cache_stats",epoch)!=reuse:
        fail("unchanged local preserved");return
    # A valid local mutation invalidates world even on budget exhaustion.
    limited=bridge.call("mixed_cached_candidates",epoch,altered,motion,1,1)
    if limited.size()!=6 or limited[0]!=2 or not bridge.call("world_cache_stats",epoch).is_empty() or not bridge.call("world_cached_candidates",epoch,al,bl,1000000,2000000).is_empty():
        fail("local mutation invalidation");return
    if not bridge.call("configure_mixed_cache",epoch,counts,counts,motion,motion) or not bridge.call("configure_world_cache",epoch,ar,br):
        fail("recovery");return
    if not equal_pairs(bridge.call("world_cached_candidates",epoch,ar,br,1000000,2000000),er):
        fail("recovery parity");return
    if not bridge.call("configure_mixed_cache",epoch,counts,counts,motion,motion) or not bridge.call("world_cache_stats",epoch).is_empty():
        fail("reconfiguration invalidation");return
    if not bridge.call("configure_world_cache",epoch,a0,b0):
        fail("reconfigure world");return
    var next:int=bridge.call("upload_geometry",coords)
    if next<=epoch or not bridge.call("world_cache_stats",next).is_empty() or not bridge.call("world_cache_stats",epoch).is_empty():
        fail("upload invalidation");return
    if not bridge.call("configure_mixed_cache",next,counts,counts,motion,motion) or not bridge.call("configure_world_cache",next,a0,b0) or not bridge.call("clear_geometry",next) or not bridge.call("world_cache_stats",next).is_empty():
        fail("clear lifecycle");return
    print("APEX_WORLD_CACHE "+JSON.stringify({"status":"PASS","cases":3,"components":196,"triangles":57856,"pairs":all_pairs,"build_us":build_us,"repeat_transformed":0,"atomic_reject":true,"budget_retry":true,"local_mutation_invalidation":true,"local_reconfigure_invalidation":true,"generation_invalidation":true}))
    quit(0)
