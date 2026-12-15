extends SceneTree
const FACES:int=28928
const GROUPS:int=98
const N:int=24
const REPEATS:int=32
const TOTAL:int=276*FACES*FACES
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_TRACY_FAIL "+s)
    quit(1)
func run()->void:
    var m:String=OS.get_environment("APEX_MIXED_FIXTURE")
    var g:String=OS.get_environment("APEX_GRID_FIXTURE")
    var traced:bool=OS.get_environment("APEX_TRACE_REQUIRED")=="1"
    if m.is_empty() or g.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("fixture");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("grid_buffer_contract_version")!=1:
        fail("contract");return
    if traced:
        var deadline:int=Time.get_ticks_msec()+20000
        while not bridge.call("tracy_connected") and Time.get_ticks_msec()<deadline:
            OS.delay_msec(10)
        if not bridge.call("tracy_connected"):
            fail("capture handshake");return
    elif bridge.call("tracy_connected"):
        fail("unexpected profiler");return
    var local:=FileAccess.get_file_as_bytes(m.path_join("mixed.bin")).to_float64_array()
    var offset:int=4+GROUPS+9*FACES
    if local.size()<offset+1+26*GROUPS or local[0]!=3065107 or local[1]!=FACES or local[2]!=GROUPS:
        fail("local header");return
    var counts:=local.slice(4,4+GROUPS)
    var coords:=local.slice(4+GROUPS,offset)
    var pose:=local.slice(offset+1,offset+1+26*GROUPS)
    var epoch:int=bridge.call("upload_geometry",coords)
    if epoch<=0:
        fail("upload");return
    var all_local:=PackedFloat64Array()
    for i in range(N):all_local.append_array(pose)
    var data:=FileAccess.get_file_as_bytes(g.path_join("grid.bin")).to_float64_array()
    if data.size()<4 or data[0]!=3065110 or data[1]!=FACES or data[2]!=N or data[3]!=2:
        fail("grid header");return
    var pos:int=4
    var pages:int=0
    var total:int=0
    var previous_token:int=0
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
        var times:Array=[]
        var read_times:Array=[]
        var previous:=PackedFloat64Array()
        for trial in range(REPEATS):
            if traced and not bridge.call("tracy_connected"):
                fail("lost capture");return
            var t:=Time.get_ticks_usec()
            var header:PackedFloat64Array=bridge.call("grid_buffer_begin",epoch,1000000,2000000)
            times.append(Time.get_ticks_usec()-t)
            if header.size()!=7 or header[0]!=3 or header[1]!=TOTAL or header[2]+header[5]!=TOTAL or header[5]!=n or header[6]<=previous_token:
                fail("header");return
            previous_token=int(header[6])
            if trial>0 and header.slice(0,6)!=previous:
                fail("repeat");return
            previous=header.slice(0,6)
            t=Time.get_ticks_usec()
            for start in range(0,n,4096):
                var count:int=mini(4096,n-start)
                var page:PackedFloat64Array=bridge.call("grid_buffer_page",epoch,previous_token,start,count)
                if page!=expected.slice(2*start,2*(start+count)):
                    fail("page parity");return
                pages+=1
            read_times.append(Time.get_ticks_usec()-t)
            total+=n
        print("APEX_TRACY_CASE "+JSON.stringify({"name":name,"pairs":n,"repeats":REPEATS,"begin_us":times,"paged_validation_us":read_times}))
    if pos!=data.size():
        fail("inventory");return
    if not bridge.call("grid_buffer_release",epoch,previous_token):
        fail("release");return
    print("APEX_TRACY_WORKLOAD "+JSON.stringify({"status":"PASS","traced":traced,"cases":2,"repeats_per_case":REPEATS,"pairs":total,"pages":pages,"instances":N,"triangles":N*FACES}))
    quit(0)
