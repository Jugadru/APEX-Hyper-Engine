extends SceneTree
const ROWS:int=580
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_LINK_FAIL "+s)
    quit(1)
func run()->void:
    var dir:String=OS.get_environment("APEX_LINK_FIXTURE")
    if dir.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("missing fixture or bridge");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("linkage_motion_contract_version")!=1:
        fail("contract");return
    var coords:=FileAccess.get_file_as_bytes(dir.path_join("geometry.bin")).to_float64_array()
    var rows:=FileAccess.get_file_as_bytes(dir.path_join("rows.bin")).to_float64_array()
    var expected:=FileAccess.get_file_as_bytes(dir.path_join("expected.bin")).to_float64_array()
    if coords.size()!=ROWS*9 or rows.size()!=ROWS*26 or expected.size()!=ROWS*6:
        fail("inventory");return
    var epoch:int=bridge.call("upload_geometry",coords)
    if epoch<=0 or bridge.call("geometry_count",epoch)!=ROWS:
        fail("upload");return
    var t:=Time.get_ticks_usec()
    var got:PackedFloat64Array=bridge.call("linkage_motion_bounds_indexed",epoch,rows)
    var elapsed:int=Time.get_ticks_usec()-t
    if got.size()!=ROWS*6 or bridge.call("linkage_motion_bounds_indexed",epoch,rows)!=got:
        fail("batch or repeat");return
    var max_excess:float=0.0
    for j in range(got.size()):
        var delta:float=expected[j]-got[j] if j%6<3 else got[j]-expected[j]
        if not is_finite(got[j]) or delta<0.0 or delta>1e-8:
            fail("enclosure "+str(j)+" delta="+str(delta));return
        max_excess=maxf(max_excess,delta)
    var one:=rows.slice(0,26)
    for x in [-1.0,float(ROWS),0.5,NAN,INF]:
        var bad:=one.duplicate()
        bad[0]=x
        if not bridge.call("linkage_motion_bounds_indexed",epoch,bad).is_empty():
            fail("ordinal");return
    for x in [NAN,INF,-INF,10001.0]:
        var bad:=one.duplicate()
        bad[1]=x
        if not bridge.call("linkage_motion_bounds_indexed",epoch,bad).is_empty():
            fail("coefficient");return
    for x in [0.0,-1.0,0.0009,NAN,INF]:
        var bad:=one.duplicate()
        bad[19]=x
        if not bridge.call("linkage_motion_bounds_indexed",epoch,bad).is_empty():
            fail("height");return
    for index in [20,22]:
        for ab in [[-1.01,0.0],[0.0,1.01],[0.2,-0.2],[NAN,0.0],[0.0,INF]]:
            var bad:=one.duplicate()
            bad[index]=ab[0];bad[index+1]=ab[1]
            if not bridge.call("linkage_motion_bounds_indexed",epoch,bad).is_empty():
                fail("angle interval");return
    for ab in [[1.0,-1.0],[NAN,0.0],[0.0,10001.0]]:
        var bad:=one.duplicate()
        bad[24]=ab[0];bad[25]=ab[1]
        if not bridge.call("linkage_motion_bounds_indexed",epoch,bad).is_empty():
            fail("heave");return
    var collapse:=one.duplicate()
    for k in range(3):
        collapse[16+k]=collapse[13+k]
    for k in range(20,26):collapse[k]=0.0
    if not bridge.call("linkage_motion_bounds_indexed",epoch,collapse).is_empty():
        fail("collapsed link");return
    var oversize:=PackedFloat64Array()
    oversize.resize(4097*26)
    for bad in [PackedFloat64Array(),one.slice(0,25),oversize]:
        if not bridge.call("linkage_motion_bounds_indexed",epoch,bad).is_empty():
            fail("malformed");return
    var good:PackedFloat64Array=bridge.call("linkage_motion_bounds_indexed",epoch,one)
    var mixed:=one.duplicate()
    mixed.append_array(collapse)
    if good.size()!=6 or not bridge.call("linkage_motion_bounds_indexed",epoch,mixed).is_empty() or bridge.call("linkage_motion_bounds_indexed",epoch,one)!=good:
        fail("atomic reject");return
    if not bridge.call("clear_geometry",epoch) or not bridge.call("linkage_motion_bounds_indexed",epoch,one).is_empty():
        fail("stale epoch");return
    print("APEX_LINK_BRIDGE "+JSON.stringify({"status":"PASS","rows":ROWS,"fields":got.size(),"max_excess":max_excess,"invalid_ordinals":5,"invalid_coefficients":4,"invalid_heights":5,"invalid_angles":10,"invalid_heave":3,"malformed_batches":3,"collapse_rejected":true,"atomic_reject":true,"repeat":true,"stale_epoch":true,"query_us":elapsed}))
    quit(0)
