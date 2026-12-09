extends SceneTree
const FACES:int=28928
const GROUPS:int=98
const TOTAL:int=836829184
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_MIXED_FAIL "+s)
    quit(1)
func run()->void:
    var dir:String=OS.get_environment("APEX_MIXED_FIXTURE")
    if dir.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("missing fixture or bridge");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("mixed_motion_contract_version")!=1:
        fail("contract");return
    var data:=FileAccess.get_file_as_bytes(dir.path_join("mixed.bin")).to_float64_array()
    var pos:int=4+GROUPS+9*FACES
    if data.size()<pos or data[0]!=3065107 or data[1]!=FACES or data[2]!=GROUPS or data[3]!=3:
        fail("header");return
    var counts:=data.slice(4,4+GROUPS)
    var coords:=data.slice(4+GROUPS,pos)
    coords.append_array(coords.duplicate())
    var epoch:int=bridge.call("upload_geometry",coords)
    if epoch<=0 or bridge.call("geometry_count",epoch)!=2*FACES:
        fail("upload");return
    var all_pairs:int=0
    var totals:int=0
    var budget_checks:int=0
    var invalid_checks:int=0
    var last_a:=PackedFloat64Array()
    var last_b:=PackedFloat64Array()
    var last_expected:=PackedFloat64Array()
    for name in ["separated","side","rear"]:
        if pos+1+2*GROUPS*26>data.size():
            fail("truncated "+name);return
        var n:int=int(data[pos])
        pos+=1
        if n<0 or n>1000000 or pos+2*GROUPS*26+2*n>data.size() or (n==0)!=(name=="separated"):
            fail("count "+name);return
        var ma:=data.slice(pos,pos+GROUPS*26)
        var mb:=data.slice(pos+GROUPS*26,pos+2*GROUPS*26)
        pos+=2*GROUPS*26
        var expected:=data.slice(pos,pos+2*n)
        pos+=2*n
        var start:=Time.get_ticks_usec()
        var got:PackedFloat64Array=bridge.call("mixed_motion_candidates",epoch,counts,counts,ma,mb,1000000,2000000)
        var query_us:int=Time.get_ticks_usec()-start
        if got.size()!=6+2*n or got[0]!=3 or got[1]!=TOTAL or got[2]+got[5]!=TOTAL or got[5]!=n or got.slice(6)!=expected:
            fail("candidate equality "+name+" expected="+str(n)+" actual="+str(got[5] if got.size()>=6 else -1));return
        if bridge.call("mixed_motion_candidates",epoch,counts,counts,ma,mb,1000000,2000000)!=got:
            fail("repeat "+name);return
        if n>1:
            for limits in [[1,2000000],[1000000,1]]:
                var bounded:PackedFloat64Array=bridge.call("mixed_motion_candidates",epoch,counts,counts,ma,mb,limits[0],limits[1])
                if bounded.size()!=6 or bounded[0]!=2 or bounded[1]!=0 or bounded[5]!=0:
                    fail("partial budget result "+name);return
                budget_checks+=1
        all_pairs+=n
        totals+=TOTAL
        last_a=ma;last_b=mb;last_expected=got
        print("APEX_MIXED_BRIDGE_CASE "+JSON.stringify({"name":name,"pairs":n,"culled":int(got[2]),"visits":int(got[4]),"query_us":query_us}))
    if pos!=data.size() or budget_checks!=4:
        fail("inventory or budgets");return
    for x in [0.0,4.0,1.5,NAN,INF]:
        var bad:=last_b.duplicate()
        bad[0]=x
        if not bridge.call("mixed_motion_candidates",epoch,counts,counts,last_a,bad,1000000,2000000).is_empty():
            fail("invalid tag");return
        invalid_checks+=1
    for x in [0.0,0.5,NAN,INF]:
        var bad:=counts.duplicate()
        bad[0]=x
        if not bridge.call("mixed_motion_candidates",epoch,counts,bad,last_a,last_b,1000000,2000000).is_empty():
            fail("invalid count");return
        invalid_checks+=1
    var padded:=last_b.duplicate()
    var wheel_index:int=-1
    var link_index:int=-1
    for g in range(GROUPS):
        if last_b[g*26]==1 and wheel_index<0:wheel_index=g
        if last_b[g*26]==3 and link_index<0:link_index=g
    if wheel_index<0 or link_index<0:
        fail("missing motion type");return
    padded[wheel_index*26+25]=1.0
    var collapsed:=last_b.duplicate()
    var base:int=link_index*26
    for k in range(3):collapsed[base+16+k]=collapsed[base+13+k]
    for k in range(20,26):collapsed[base+k]=0.0
    for bad in [padded,collapsed,last_b.slice(0,last_b.size()-1)]:
        if not bridge.call("mixed_motion_candidates",epoch,counts,counts,last_a,bad,1000000,2000000).is_empty():
            fail("invalid payload");return
        invalid_checks+=1
    if bridge.call("mixed_motion_candidates",epoch,counts,counts,last_a,last_b,1000000,2000000)!=last_expected:
        fail("atomic rejection");return
    if not bridge.call("clear_geometry",epoch) or not bridge.call("mixed_motion_candidates",epoch,counts,counts,last_a,last_b,1000000,2000000).is_empty():
        fail("stale epoch");return
    print("APEX_MIXED_BRIDGE "+JSON.stringify({"status":"PASS","cases":3,"triangles":2*FACES,"components":196,"pairs":all_pairs,"total":totals,"culled":totals-all_pairs,"budget_checks":budget_checks,"invalid_checks":invalid_checks,"repeat":true,"atomic_reject":true,"stale_epoch":true}))
    quit(0)
