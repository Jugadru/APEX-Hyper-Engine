extends SceneTree
const ROWS:int=57860
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_AFFINE_FAIL "+s)
    quit(1)
func run()->void:
    var dir:String=OS.get_environment("APEX_AFFINE_FIXTURE")
    if dir.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("missing fixture or bridge");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("affine_contract_version")!=1:
        fail("contract");return
    var coords:=FileAccess.get_file_as_bytes(dir.path_join("geometry.bin")).to_float64_array()
    var rows:=FileAccess.get_file_as_bytes(dir.path_join("rows.bin")).to_float64_array()
    var expected:=FileAccess.get_file_as_bytes(dir.path_join("expected.bin")).to_float64_array()
    if coords.size()!=28932*9 or rows.size()!=ROWS*25 or expected.size()!=ROWS*6:
        fail("inventory");return
    var epoch:int=bridge.call("upload_geometry",coords)
    if epoch<=0 or bridge.call("geometry_count",epoch)!=28932:
        fail("upload");return
    var max_excess:float=0.0
    var checked:int=0
    var elapsed:int=0
    for start in range(0,ROWS,4096):
        var end:int=mini(start+4096,ROWS)
        var input:=rows.slice(start*25,end*25)
        var t:=Time.get_ticks_usec()
        var got:PackedFloat64Array=bridge.call("affine_bounds_indexed",epoch,input)
        elapsed+=Time.get_ticks_usec()-t
        if got.size()!=(end-start)*6:
            fail("batch "+str(start));return
        if bridge.call("affine_bounds_indexed",epoch,input)!=got:
            fail("repeat");return
        for j in range(got.size()):
            var ref:float=expected[start*6+j]
            var delta:float=ref-got[j] if j%6<3 else got[j]-ref
            if not is_finite(got[j]) or delta<0.0 or delta>1e-9:
                fail("exact containment field "+str(start*6+j)+" delta="+str(delta));return
            max_excess=maxf(max_excess,delta)
            checked+=1
    var one:=rows.slice(0,25)
    for x in [-1.0,28932.0,0.5,NAN,INF]:
        var bad:=one.duplicate()
        bad[0]=x
        if not bridge.call("affine_bounds_indexed",epoch,bad).is_empty():
            fail("invalid ordinal");return
    for x in [NAN,INF,-INF,10001.0]:
        var bad:=one.duplicate()
        bad[1]=x
        if not bridge.call("affine_bounds_indexed",epoch,bad).is_empty():
            fail("invalid coefficient");return
    var huge:=one.duplicate()
    huge[0]=28928.0
    huge[1]=10000.0
    if not bridge.call("affine_bounds_indexed",epoch,huge).is_empty():
        fail("out of bounds domain");return
    var oversize:=PackedFloat64Array()
    oversize.resize(4097*25)
    for bad in [PackedFloat64Array(),one.slice(0,24),oversize]:
        if not bridge.call("affine_bounds_indexed",epoch,bad).is_empty():
            fail("batch validation");return
    var good:PackedFloat64Array=bridge.call("affine_bounds_indexed",epoch,one)
    var mixed:=one.duplicate()
    mixed.append_array(huge)
    if good.size()!=6 or not bridge.call("affine_bounds_indexed",epoch,mixed).is_empty() or bridge.call("affine_bounds_indexed",epoch,one)!=good:
        fail("atomic reject");return
    if not bridge.call("clear_geometry",epoch) or not bridge.call("affine_bounds_indexed",epoch,one).is_empty():
        fail("stale epoch");return
    print("APEX_AFFINE_BRIDGE "+JSON.stringify({"status":"PASS","rows":ROWS,"fields":checked,"max_excess":max_excess,"invalid_ordinals":5,"invalid_coefficients":4,"invalid_domain":1,"malformed_batches":3,"atomic_reject":true,"repeat":true,"stale_epoch":true,"query_us":elapsed}))
    quit(0)
