extends SceneTree
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_BODY_FAIL "+s)
    quit(1)
func run()->void:
    var dir:String=OS.get_environment("APEX_BODY_FIXTURE")
    if dir.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("missing fixture or bridge");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("body_motion_contract_version")!=1:
        fail("contract");return
    var coords:=FileAccess.get_file_as_bytes(dir.path_join("geometry.bin")).to_float64_array()
    var rows:=FileAccess.get_file_as_bytes(dir.path_join("rows.bin")).to_float64_array()
    var expected:=FileAccess.get_file_as_bytes(dir.path_join("expected.bin")).to_float64_array()
    @warning_ignore("integer_division")
    var n:int=coords.size()/9
    if n<=4 or n>28928 or coords.size()!=n*9 or rows.size()!=n*24 or expected.size()!=n*6:
        fail("inventory");return
    var epoch:int=bridge.call("upload_geometry",coords)
    if epoch<=0 or bridge.call("geometry_count",epoch)!=n:
        fail("upload");return
    var max_excess:float=0.0
    var checked:int=0
    var elapsed:int=0
    for start in range(0,n,4096):
        var end:int=mini(start+4096,n)
        var input:=rows.slice(start*24,end*24)
        var t:=Time.get_ticks_usec()
        var got:PackedFloat64Array=bridge.call("body_motion_bounds_indexed",epoch,input)
        elapsed+=Time.get_ticks_usec()-t
        if got.size()!=(end-start)*6:
            fail("batch "+str(start));return
        if bridge.call("body_motion_bounds_indexed",epoch,input)!=got:
            fail("repeat");return
        for j in range(got.size()):
            var ref:float=expected[start*6+j]
            var delta:float=ref-got[j] if j%6<3 else got[j]-ref
            if not is_finite(got[j]) or delta<0.0 or delta>1e-8:
                fail("enclosure "+str(start*6+j)+" delta="+str(delta));return
            max_excess=maxf(max_excess,delta)
            checked+=1
    var one:=rows.slice(0,24)
    for x in [-1.0,float(n),0.5,NAN,INF]:
        var bad:=one.duplicate()
        bad[0]=x
        if not bridge.call("body_motion_bounds_indexed",epoch,bad).is_empty():
            fail("ordinal");return
    for x in [NAN,INF,-INF,10001.0]:
        var bad:=one.duplicate()
        bad[1]=x
        if not bridge.call("body_motion_bounds_indexed",epoch,bad).is_empty():
            fail("coefficient");return
    for index in [16,18,20]:
        for ab in [[-1.01,0.0],[0.0,1.01],[0.2,-0.2],[NAN,0.0],[0.0,INF]]:
            var bad:=one.duplicate()
            bad[index]=ab[0];bad[index+1]=ab[1]
            if not bridge.call("body_motion_bounds_indexed",epoch,bad).is_empty():
                fail("angle interval");return
    for ab in [[1.0,-1.0],[NAN,0.0],[0.0,10001.0]]:
        var bad:=one.duplicate()
        bad[22]=ab[0];bad[23]=ab[1]
        if not bridge.call("body_motion_bounds_indexed",epoch,bad).is_empty():
            fail("heave");return
    var oversize:=PackedFloat64Array()
    oversize.resize(4097*24)
    for bad in [PackedFloat64Array(),one.slice(0,23),oversize]:
        if not bridge.call("body_motion_bounds_indexed",epoch,bad).is_empty():
            fail("malformed");return
    var good:PackedFloat64Array=bridge.call("body_motion_bounds_indexed",epoch,one)
    var mixed:=one.duplicate()
    var invalid:=one.duplicate()
    invalid[17]=2.0
    mixed.append_array(invalid)
    if good.size()!=6 or not bridge.call("body_motion_bounds_indexed",epoch,mixed).is_empty() or bridge.call("body_motion_bounds_indexed",epoch,one)!=good:
        fail("atomic reject");return
    if not bridge.call("clear_geometry",epoch) or not bridge.call("body_motion_bounds_indexed",epoch,one).is_empty():
        fail("stale epoch");return
    print("APEX_BODY_BRIDGE "+JSON.stringify({"status":"PASS","rows":n,"fields":checked,"max_excess":max_excess,"invalid_ordinals":5,"invalid_coefficients":4,"invalid_angles":15,"invalid_heave":3,"malformed_batches":3,"atomic_reject":true,"repeat":true,"stale_epoch":true,"query_us":elapsed}))
    quit(0)
