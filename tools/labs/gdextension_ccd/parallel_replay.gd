extends SceneTree
const FACES:int=28928
const GROUPS:int=98
const N:int=24
const TOTAL:int=276*FACES*FACES
const REPEATS:int=32
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_PARALLEL_FAIL "+s)
    quit(1)
func budget(got:PackedFloat64Array)->bool:
    return got==PackedFloat64Array([2,0,0,0,0,0])
func run()->void:
    var m:String=OS.get_environment("APEX_MIXED_FIXTURE")
    var g:String=OS.get_environment("APEX_GRID_FIXTURE")
    if m.is_empty() or g.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("fixture");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("parallel_grid_contract_version")!=1:
        fail("contract");return
    var local:=FileAccess.get_file_as_bytes(m.path_join("mixed.bin")).to_float64_array()
    var offset:int=4+GROUPS+9*FACES
    if local.size()<offset+1+26*GROUPS or local[0]!=3065107 or local[1]!=FACES or local[2]!=GROUPS:
        fail("local header");return
    var counts:=local.slice(4,4+GROUPS)
    var coords:=local.slice(4+GROUPS,offset)
    var pose:=local.slice(offset+1,offset+1+26*GROUPS)
    var epoch:int=bridge.call("upload_geometry",coords)
    if epoch<=0 or not bridge.call("grid_parallel_candidates",epoch,4,1000000,2000000).is_empty():
        fail("unconfigured");return
    var all_local:=PackedFloat64Array()
    for i in range(N):all_local.append_array(pose)
    var data:=FileAccess.get_file_as_bytes(g.path_join("grid.bin")).to_float64_array()
    if data.size()<4 or data[0]!=3065110 or data[1]!=FACES or data[2]!=N or data[3]!=2:
        fail("grid header");return
    var pos:int=4
    var total:int=0
    var failures:int=0
    var exact:int=0
    var last_world:=PackedFloat64Array()
    for name in ["clusters","moved"]:
        if pos+N*11+2>data.size():
            fail("truncated");return
        var world:=data.slice(pos,pos+N*11)
        pos+=N*11
        var roots:int=int(data[pos])
        var n:int=int(data[pos+1])
        pos+=2
        if roots<=1 or n<=0 or n>1000000 or pos+2*roots+4*n+276>data.size():
            fail("fixture size");return
        pos+=2*roots
        var expected:=data.slice(pos,pos+2*n)
        pos+=4*n+276
        if name=="clusters":
            if not bridge.call("configure_fleet",epoch,counts,N,all_local,world):
                fail("configure");return
        else:
            if not bridge.call("update_fleet_instance",epoch,1,pose,world.slice(11,22)):
                fail("move");return
        var serial:PackedFloat64Array=bridge.call("grid_triangle_candidates",epoch,1000000,2000000)
        if serial.size()!=6+2*n or serial[0]!=3 or serial[1]!=TOTAL or serial[2]+serial[5]!=TOTAL or serial[5]!=n or serial.slice(6)!=expected:
            fail("reference");return
        var header:PackedFloat64Array=bridge.call("grid_buffer_begin",epoch,1000000,2000000)
        if header.size()!=7 or header.slice(0,6)!=serial.slice(0,6):
            fail("buffer reference");return
        var token:int=int(header[6])
        var samples:Dictionary={1:[],2:[],4:[]}
        # Rotate order each trial to reduce fixed-order timing bias.
        var modes:Array=[1,2,4]
        for trial in range(REPEATS):
            for j in range(3):
                var workers:int=modes[(trial+j)%3]
                var t:int=Time.get_ticks_usec()
                var got:PackedFloat64Array=bridge.call("grid_parallel_candidates",epoch,workers,1000000,2000000)
                var dt:int=Time.get_ticks_usec()-t
                if got!=serial:
                    fail("parallel parity "+name+" "+str(workers)+" "+str(trial));return
                samples[workers].append(dt)
                total+=n
        for workers in modes:
            # Exact global limits succeed; smaller limits must fail without
            # partial results, identically on all worker schedules.
            if bridge.call("grid_parallel_candidates",epoch,workers,n,int(serial[4]))!=serial:
                fail("exact budget "+str(workers));return
            exact+=1
            for limits in [[n-1,2000000],[n,int(serial[4])-1],[1,1]]:
                for k in range(3):
                    if not budget(bridge.call("grid_parallel_candidates",epoch,workers,limits[0],limits[1])):
                        fail("budget failure "+str(workers));return
                    failures+=1
            if bridge.call("grid_parallel_candidates",epoch,workers,1000000,2000000)!=serial:
                fail("retry");return
            print("APEX_PARALLEL_CASE "+JSON.stringify({"name":name,"workers":workers,"pairs":n,"visits":int(serial[4]),"checks":int(serial[3]),"samples_us":samples[workers]}))
        if bridge.call("grid_buffer_page",epoch,token,0,1)!=expected.slice(0,2):
            fail("buffer isolation");return
        for w in [0,3,5,-1]:
            if not bridge.call("grid_parallel_candidates",epoch,w,1000000,2000000).is_empty():
                fail("invalid workers");return
        last_world=world
    if pos!=data.size():
        fail("inventory");return
    var far:=PackedFloat64Array([0,0,0,0,0,0,0,0,0,0,0,0,0,8,0,0,8,0,0,8,0,0])
    if not bridge.call("configure_fleet",epoch,counts,2,all_local.slice(0,52*GROUPS),far):
        fail("empty setup");return
    var empty:PackedFloat64Array=bridge.call("grid_triangle_candidates",epoch,1000000,2000000)
    if empty.size()!=6 or empty[0]!=3 or empty[5]!=0:
        fail("empty scalar");return
    for w in [1,2,4]:
        if bridge.call("grid_parallel_candidates",epoch,w,1000000,2000000)!=empty:
            fail("empty parallel");return
    var next:int=bridge.call("upload_geometry",coords)
    if next<=epoch or not bridge.call("grid_parallel_candidates",epoch,4,1000000,2000000).is_empty() or not bridge.call("grid_parallel_candidates",next,4,1000000,2000000).is_empty():
        fail("generation");return
    print("APEX_PARALLEL "+JSON.stringify({"status":"PASS","cases":2,"workers":[1,2,4],"repeats":REPEATS,"candidate_comparisons":total,"exact_budget_checks":exact,"budget_failures":failures,"buffer_isolation":true,"empty_complete":true,"generation_invalidation":true}))
    quit(0)
