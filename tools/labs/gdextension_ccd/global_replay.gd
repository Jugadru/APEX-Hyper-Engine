extends SceneTree
const FACES:int=28928
const GROUPS:int=98
const TOTAL:int=836829184
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_GLOBAL_FAIL "+s)
    quit(1)
func run()->void:
    var dir:String=OS.get_environment("APEX_GLOBAL_FIXTURE")
    var mixed_dir:String=OS.get_environment("APEX_MIXED_FIXTURE")
    if dir.is_empty() or mixed_dir.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("fixture or bridge");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("global_mixed_contract_version")!=1:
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
    var stats:PackedFloat64Array=bridge.call("mixed_cache_stats",epoch)
    if stats!=PackedFloat64Array([196,0,57856,0]):
        fail("local stats");return
    var data:=FileAccess.get_file_as_bytes(dir.path_join("global.bin")).to_float64_array()
    if data.size()<3 or data[0]!=3065108 or data[1]!=FACES or data[2]!=3:
        fail("global header");return
    var pos:int=3
    var all_pairs:int=0
    var fields:int=0
    var max_excess:float=0.0
    var last_a:=PackedFloat64Array()
    var last_b:=PackedFloat64Array()
    var last_result:=PackedFloat64Array()
    var budget_checks:int=0
    for name in ["separated","lateral","rear"]:
        if pos+23>data.size():
            fail("truncated motion");return
        var a:=data.slice(pos,pos+11)
        var b:=data.slice(pos+11,pos+22)
        var n:int=int(data[pos+22])
        pos+=23
        if n<0 or n>1000000 or pos+12*FACES+2*n>data.size() or (n==0)!=(name=="separated"):
            fail("count "+name);return
        for side in range(2):
            var ref:=data.slice(pos,pos+6*FACES)
            pos+=6*FACES
            var bounds:PackedFloat64Array=bridge.call("global_mixed_bounds",epoch,side,a if side==0 else b)
            if bounds.size()!=ref.size():
                fail("bounds "+name);return
            for j in range(bounds.size()):
                var delta:float=ref[j]-bounds[j] if j%6<3 else bounds[j]-ref[j]
                if not is_finite(bounds[j]) or delta<0.0 or delta>1e-8:
                    fail("enclosure "+name+" field="+str(j)+" delta="+str(delta));return
                max_excess=maxf(max_excess,delta)
                fields+=1
        var expected:=data.slice(pos,pos+2*n)
        pos+=2*n
        var t:=Time.get_ticks_usec()
        var got:PackedFloat64Array=bridge.call("global_mixed_candidates",epoch,a,b,1000000,2000000)
        var elapsed:int=Time.get_ticks_usec()-t
        if got.size()!=6+2*n or got[0]!=3 or got[1]!=TOTAL or got[2]+got[5]!=TOTAL or got[5]!=n or got.slice(6)!=expected:
            fail("candidate equality "+name+" expected="+str(n)+" actual="+str(got[5] if got.size()>=6 else -1));return
        if bridge.call("global_mixed_candidates",epoch,a,b,1000000,2000000)!=got or bridge.call("mixed_cache_stats",epoch)!=stats:
            fail("repeat or local mutation");return
        if n>1:
            for limits in [[1,2000000],[1000000,1]]:
                var limited:PackedFloat64Array=bridge.call("global_mixed_candidates",epoch,a,b,limits[0],limits[1])
                if limited.size()!=6 or limited[0]!=2 or limited[5]!=0:
                    fail("budget");return
                budget_checks+=1
        all_pairs+=n
        last_a=a;last_b=b;last_result=got
        print("APEX_GLOBAL_BRIDGE_CASE "+JSON.stringify({"name":name,"pairs":n,"culled":int(got[2]),"query_us":elapsed}))
    if pos!=data.size() or fields!=1041408 or budget_checks!=4:
        fail("accounting");return
    var invalid_checks:int=0
    for ab in [[-1.01,0.0],[0.0,1.01],[0.2,-0.2],[NAN,0.0],[0.0,INF]]:
        var bad:=last_b.duplicate()
        bad[0]=ab[0];bad[1]=ab[1]
        if not bridge.call("global_mixed_candidates",epoch,last_a,bad,1000000,2000000).is_empty():
            fail("invalid yaw");return
        invalid_checks+=1
    for x in [NAN,INF,10001.0]:
        var bad:=last_b.duplicate()
        bad[5]=x
        if not bridge.call("global_mixed_bounds",epoch,1,bad).is_empty():
            fail("invalid translation");return
        invalid_checks+=1
    if not bridge.call("global_mixed_bounds",epoch,2,last_a).is_empty() or not bridge.call("global_mixed_candidates",epoch,last_a,last_b.slice(0,10),1000000,2000000).is_empty():
        fail("invalid side or length");return
    invalid_checks+=2
    # Endpoints equal, nonzero middle translation: envelope must include
    # the interior displacement (1 unit at u=0.5 for middle control 2).
    var still:=PackedFloat64Array([0,0,0,0,0,0,0,0,0,0,0])
    var curved:=still.duplicate()
    curved[5]=2.0
    var base_bounds:PackedFloat64Array=bridge.call("global_mixed_bounds",epoch,0,still)
    var curve_bounds:PackedFloat64Array=bridge.call("global_mixed_bounds",epoch,0,curved)
    if base_bounds.size()!=6*FACES or curve_bounds.size()!=base_bounds.size():
        fail("curved bounds");return
    for i in range(FACES):
        if curve_bounds[i*6+3]<base_bounds[i*6+3]+1.0 or curve_bounds[i*6]>base_bounds[i*6]:
            fail("interior excursion");return
    if bridge.call("global_mixed_candidates",epoch,last_a,last_b,1000000,2000000)!=last_result or bridge.call("mixed_cache_stats",epoch)!=stats:
        fail("local state preservation");return
    if not bridge.call("clear_geometry",epoch) or not bridge.call("global_mixed_bounds",epoch,0,still).is_empty() or not bridge.call("global_mixed_candidates",epoch,last_a,last_b,1000000,2000000).is_empty():
        fail("stale epoch");return
    print("APEX_GLOBAL_BRIDGE "+JSON.stringify({"status":"PASS","cases":3,"triangles":57856,"components":196,"fields":fields,"pairs":all_pairs,"max_excess":max_excess,"budget_checks":budget_checks,"invalid_checks":invalid_checks,"repeat":true,"local_cache_unchanged":true,"interior_excursion":true,"stale_epoch":true}))
    quit(0)
