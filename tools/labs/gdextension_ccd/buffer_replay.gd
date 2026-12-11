extends SceneTree
const FACES:int=28928
const GROUPS:int=98
const N:int=24
const TOTAL:int=276*FACES*FACES
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_BUFFER_FAIL "+s)
    quit(1)
func run()->void:
    var m:String=OS.get_environment("APEX_MIXED_FIXTURE")
    var g:String=OS.get_environment("APEX_GRID_FIXTURE")
    if m.is_empty() or g.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("fixture");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("grid_buffer_contract_version")!=1:
        fail("contract");return
    var local:=FileAccess.get_file_as_bytes(m.path_join("mixed.bin")).to_float64_array()
    var offset:int=4+GROUPS+9*FACES
    if local.size()<offset+1+26*GROUPS or local[0]!=3065107 or local[1]!=FACES or local[2]!=GROUPS:
        fail("local header");return
    var counts:=local.slice(4,4+GROUPS)
    var coords:=local.slice(4+GROUPS,offset)
    var pose:=local.slice(offset+1,offset+1+26*GROUPS)
    var epoch:int=bridge.call("upload_geometry",coords)
    if epoch<=0 or not bridge.call("grid_buffer_begin",epoch,1000000,2000000).is_empty():
        fail("unconfigured");return
    var all_local:=PackedFloat64Array()
    for i in range(N):all_local.append_array(pose)
    var data:=FileAccess.get_file_as_bytes(g.path_join("grid.bin")).to_float64_array()
    if data.size()<4 or data[0]!=3065110 or data[1]!=FACES or data[2]!=N or data[3]!=2:
        fail("grid header");return
    var pos:int=4
    var last_token:int=0
    var capacity:int=0
    var total_pairs:int=0
    var total_pages:int=0
    var last_world:=PackedFloat64Array()
    var last_header:=PackedFloat64Array()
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
            if not bridge.call("grid_buffer_page",epoch,last_token,0,1).is_empty() or not bridge.call("grid_buffer_profile",epoch,last_token).is_empty():
                fail("motion invalidation");return
        var t:=Time.get_ticks_usec()
        var header:PackedFloat64Array=bridge.call("grid_buffer_begin",epoch,1000000,2000000)
        var begin_us:int=Time.get_ticks_usec()-t
        if header.size()!=7 or header[0]!=3 or header[1]!=TOTAL or header[2]+header[5]!=TOTAL or header[5]!=n:
            fail("header "+name);return
        var token:int=int(header[6])
        if token<=last_token:
            fail("token ordering");return
        var profile:PackedFloat64Array=bridge.call("grid_buffer_profile",epoch,token)
        if profile.size()!=7 or profile[4]!=8 or profile[5]!=8*n or profile[6]<profile[5]:
            fail("profile");return
        for k in range(4):
            if profile[k]<0 or not is_finite(profile[k]):
                fail("timing");return
        if capacity>0 and profile[6]!=capacity:
            fail("capacity reuse");return
        capacity=int(profile[6])
        var pages:int=0
        t=Time.get_ticks_usec()
        for start in range(0,n,4096):
            var count:int=mini(4096,n-start)
            var page:PackedFloat64Array=bridge.call("grid_buffer_page",epoch,token,start,count)
            if page!=expected.slice(2*start,2*(start+count)):
                fail("page parity "+name+" "+str(start));return
            pages+=1
        var page_us:int=Time.get_ticks_usec()-t
        t=Time.get_ticks_usec()
        var full:PackedFloat64Array=bridge.call("grid_triangle_candidates",epoch,1000000,2000000)
        var full_us:int=Time.get_ticks_usec()-t
        if full.slice(0,6)!=header.slice(0,6) or full.slice(6)!=expected:
            fail("full parity");return
        if bridge.call("grid_buffer_page",epoch,token,n-1,1)!=expected.slice(2*(n-1)) or bridge.call("grid_buffer_page",epoch,token,0,1)!=expected.slice(0,2):
            fail("random access");return
        for q in [[-1,1],[0,0],[0,4097],[n,1],[n-1,2]]:
            if not bridge.call("grid_buffer_page",epoch,token,q[0],q[1]).is_empty():
                fail("invalid range");return
        if not bridge.call("grid_buffer_page",epoch,token+1,0,1).is_empty() or not bridge.call("grid_buffer_begin",epoch,0,2000000).is_empty() or bridge.call("grid_buffer_profile",epoch,token)!=profile:
            fail("invalid token or malformed begin");return
        total_pairs+=n;total_pages+=pages
        last_token=token;last_header=header;last_world=world
        print("APEX_BUFFER_CASE "+JSON.stringify({"name":name,"pairs":n,"pages":pages,"begin_us":begin_us,"paged_validation_us":page_us,"full_us":full_us,"root_us":int(profile[0]),"search_us":int(profile[1]),"append_us":int(profile[2]),"sort_us":int(profile[3]),"payload_bytes":int(profile[5]),"capacity_bytes":capacity,"full_transfer_bytes":16*n,"page_max_bytes":65536}))
    if pos!=data.size():
        fail("inventory");return
    var bad:=last_world.slice(11,22)
    bad[1]=2.0
    if bridge.call("update_fleet_instance",epoch,1,pose,bad) or bridge.call("grid_buffer_profile",epoch,last_token).is_empty():
        fail("invalid mutation preserved");return
    if not bridge.call("update_fleet_instance",epoch,1,pose,last_world.slice(11,22)) or bridge.call("grid_buffer_profile",epoch,last_token).is_empty():
        fail("identical mutation preserved");return
    # A new valid query, even a budget failure, revokes the previous token.
    var limited:PackedFloat64Array=bridge.call("grid_buffer_begin",epoch,1,2000000)
    if limited.size()!=7 or limited[0]!=2 or limited[1]!=0 or limited[5]!=0 or limited[6]!=0 or not bridge.call("grid_buffer_page",epoch,last_token,0,1).is_empty():
        fail("pair budget");return
    limited=bridge.call("grid_buffer_begin",epoch,1000000,1)
    if limited.size()!=7 or limited[0]!=2 or limited[5]!=0 or limited[6]!=0:
        fail("visit budget");return
    var exact:PackedFloat64Array=bridge.call("grid_buffer_begin",epoch,int(last_header[5]),int(last_header[4]))
    if exact.size()!=7 or exact.slice(0,6)!=last_header.slice(0,6) or exact[6]<=last_token:
        fail("exact budget");return
    var token2:int=int(exact[6])
    var fresh:PackedFloat64Array=bridge.call("grid_buffer_begin",epoch,1000000,2000000)
    if fresh.size()!=7 or fresh.slice(0,6)!=exact.slice(0,6) or fresh[6]<=token2 or not bridge.call("grid_buffer_page",epoch,token2,0,1).is_empty():
        fail("new publication");return
    var token3:int=int(fresh[6])
    if not bridge.call("grid_buffer_release",epoch,token3) or bridge.call("grid_buffer_release",epoch,token3) or not bridge.call("grid_buffer_profile",epoch,token3).is_empty():
        fail("release");return
    # Complete empty result is not a failed query.
    var far:=PackedFloat64Array([0,0,0,0,0,0,0,0,0,0,0,0,0,8,0,0,8,0,0,8,0,0])
    if not bridge.call("configure_fleet",epoch,counts,2,all_local.slice(0,52*GROUPS),far):
        fail("separated configure");return
    var empty:PackedFloat64Array=bridge.call("grid_buffer_begin",epoch,1000000,2000000)
    if empty.size()!=7 or empty[0]!=3 or empty[1]!=FACES*FACES or empty[2]!=empty[1] or empty[5]!=0 or empty[6]<=token3:
        fail("complete empty");return
    var empty_token:int=int(empty[6])
    var empty_profile:PackedFloat64Array=bridge.call("grid_buffer_profile",epoch,empty_token)
    if empty_profile.size()!=7 or empty_profile[5]!=0 or empty_profile[6]!=0 or not bridge.call("grid_buffer_page",epoch,empty_token,0,1).is_empty():
        fail("empty or release capacity");return
    if not bridge.call("configure_fleet",epoch,counts,2,all_local.slice(0,52*GROUPS),far) or not bridge.call("grid_buffer_profile",epoch,empty_token).is_empty():
        fail("reconfigure invalidation");return
    var again:PackedFloat64Array=bridge.call("grid_buffer_begin",epoch,1000000,2000000)
    if again.size()!=7 or again[6]<=empty_token:
        fail("reconfigure token");return
    var next:int=bridge.call("upload_geometry",coords)
    if next<=epoch or not bridge.call("grid_buffer_profile",epoch,int(again[6])).is_empty() or not bridge.call("grid_buffer_begin",next,1000000,2000000).is_empty():
        fail("upload invalidation");return
    if not bridge.call("configure_fleet",next,counts,2,all_local.slice(0,52*GROUPS),far):
        fail("clear setup");return
    again=bridge.call("grid_buffer_begin",next,1000000,2000000)
    if again.size()!=7 or again[6]<=empty_token or not bridge.call("clear_geometry",next) or not bridge.call("grid_buffer_profile",next,int(again[6])).is_empty():
        fail("clear lifecycle");return
    print("APEX_BUFFER "+JSON.stringify({"status":"PASS","cases":2,"pairs":total_pairs,"pages":total_pages,"capacity_reuse":true,"invalid_ranges":10,"budget_checks":2,"exact_budget":true,"empty_complete":true,"atomic_reject":true,"motion_invalidation":true,"reconfigure_invalidation":true,"generation_invalidation":true,"release":true}))
    quit(0)
