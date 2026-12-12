# GEO-05A: controlled articulated component motion, original full meshes.
extends SceneTree
const FACES:int=28928
const GROUPS:int=98
const TOTAL:int=836829184
func _initialize()->void:
    call_deferred("run")
func fail(message:String)->void:
    printerr("APEX_ARTICULATED_FAIL "+message)
    quit(1)
func run()->void:
    var dir:String=OS.get_environment("APEX_ARTICULATED_FIXTURE_DIR")
    if dir.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("missing fixtures or bridge");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("forest_contract_version")!=1:
        fail("contract");return
    var cases:int=0
    var candidate_total:int=0
    var computed_total:int=0
    var reused_total:int=0
    var previous_epoch:int=-1
    for name in ["dry_01","wet_01"]:
        var raw:=FileAccess.get_file_as_bytes(dir.path_join(name+".bin"))
        if raw.size()%8!=0:
            fail("alignment "+name);return
        var data:=raw.to_float64_array()
        var pos:int=4+2*GROUPS+2*FACES*9
        if data.size()<pos or data[0]!=3065105 or data[1]!=2*FACES or data[2]!=GROUPS or data[3]!=3:
            fail("header "+name);return
        var counts_a:=data.slice(4,4+GROUPS)
        var counts_b:=data.slice(4+GROUPS,4+2*GROUPS)
        var epoch:int=bridge.call("upload_geometry",data.slice(4+2*GROUPS,pos))
        if epoch<=previous_epoch or bridge.call("geometry_count",epoch)!=2*FACES:
            fail("upload "+name);return
        if previous_epoch>0 and not bridge.call("forest_cache_stats",previous_epoch).is_empty():
            fail("stale epoch "+name);return
        previous_epoch=epoch
        if not bridge.call("configure_forest",epoch,counts_a,counts_b):
            fail("forest "+name);return
        for state in range(3):
            var label:String="%s:%d" % [name,state]
            if pos+3+2*GROUPS*13>data.size():
                fail("truncated motion "+label);return
            var changed:int=int(data[pos])
            var computed:int=int(data[pos+1])
            var n:int=int(data[pos+2])
            pos+=3
            if changed!=(8 if state==1 else 196) or computed<1 or computed>2*FACES or n<1 or n>100000 or pos+2*GROUPS*13+2*n>data.size():
                fail("accounting "+label);return
            var ma:=data.slice(pos,pos+GROUPS*13)
            var mb:=data.slice(pos+GROUPS*13,pos+2*GROUPS*13)
            pos+=2*GROUPS*13
            var expected:=data.slice(pos,pos+2*n)
            pos+=2*n
            var start:=Time.get_ticks_usec()
            var got:PackedFloat64Array=bridge.call("forest_candidates",epoch,ma,mb,100000,2000000)
            var query_us:int=Time.get_ticks_usec()-start
            if got.size()!=9+2*n or got[0]!=3 or got[1]!=TOTAL or got[2]+got[8]!=TOTAL or got[8]!=n or got.slice(9)!=expected:
                fail("candidate equality "+label+" expected="+str(n)+" actual="+str(got[8] if got.size()>=9 else -1));return
            var stats:PackedFloat64Array=bridge.call("forest_cache_stats",epoch)
            if stats!=PackedFloat64Array([changed,196-changed,computed,2*FACES-computed]):
                fail("cache accounting "+label+" "+str(stats));return
            start=Time.get_ticks_usec()
            var repeated:PackedFloat64Array=bridge.call("forest_candidates",epoch,ma,mb,100000,2000000)
            var repeat_us:int=Time.get_ticks_usec()-start
            if repeated.size()!=got.size() or repeated.slice(0,5)!=got.slice(0,5) or repeated.slice(8)!=got.slice(8) or repeated[5]!=0 or repeated[6]!=196 or repeated[7]!=0 or bridge.call("forest_cache_stats",epoch)!=PackedFloat64Array([0,196,0,2*FACES]):
                fail("repeat "+label);return
            cases+=1
            candidate_total+=n
            computed_total+=computed
            reused_total+=2*FACES-computed
            print("APEX_ARTICULATED_BRIDGE_CASE "+JSON.stringify({"name":name,"state":state,"pairs":n,"computed_components":changed,"computed_triangles":computed,"reused_triangles":2*FACES-computed,"repeat_computed":0,"query_us":query_us,"repeat_us":repeat_us}))
        if pos!=data.size():
            fail("trailing fixture "+name);return
    if cases!=6 or computed_total+reused_total!=cases*2*FACES or not bridge.call("clear_geometry",previous_epoch):
        fail("totals or cleanup");return
    print("APEX_ARTICULATED_BRIDGE "+JSON.stringify({"status":"PASS","cases":cases,"pairs":candidate_total,"computed_triangles":computed_total,"reused_triangles":reused_total,"repeat_computed":0,"scope":"controlled original component motion broad phase"}))
    quit(0)
