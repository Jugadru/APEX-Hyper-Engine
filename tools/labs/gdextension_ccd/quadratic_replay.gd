extends SceneTree
const ROWS:int=57862
const DEPTH:int=4
func _initialize()->void:
    call_deferred("run")
func fail(s:String)->void:
    printerr("APEX_QUADRATIC_FAIL "+s)
    quit(1)
func run()->void:
    var dir:String=OS.get_environment("APEX_QUADRATIC_FIXTURE")
    if dir.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("missing fixture or bridge");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("quadratic_affine_contract_version")!=1:
        fail("contract");return
    var coords:=FileAccess.get_file_as_bytes(dir.path_join("geometry.bin")).to_float64_array()
    var rows:=FileAccess.get_file_as_bytes(dir.path_join("rows.bin")).to_float64_array()
    var expected:=FileAccess.get_file_as_bytes(dir.path_join("expected.bin")).to_float64_array()
    var slack:=FileAccess.get_file_as_bytes(dir.path_join("slack.bin")).to_float64_array()
    if coords.size()!=28934*9 or rows.size()!=ROWS*37 or expected.size()!=ROWS*6 or slack.size()!=ROWS*3:
        fail("inventory");return
    var epoch:int=bridge.call("upload_geometry",coords)
    if epoch<=0 or bridge.call("geometry_count",epoch)!=28934:
        fail("upload");return
    var max_excess:float=0.0
    var max_coarse:float=0.0
    var checked:int=0
    var improved:int=0
    var elapsed:int=0
    for start in range(0,ROWS,1024):
        var end:int=mini(start+1024,ROWS)
        var input:=rows.slice(start*37,end*37)
        var coarse:PackedFloat64Array=bridge.call("quadratic_affine_bounds_indexed",epoch,input,0)
        var t:=Time.get_ticks_usec()
        var got:PackedFloat64Array=bridge.call("quadratic_affine_bounds_indexed",epoch,input,DEPTH)
        elapsed+=Time.get_ticks_usec()-t
        if got.size()!=(end-start)*6 or coarse.size()!=got.size():
            fail("batch "+str(start));return
        if bridge.call("quadratic_affine_bounds_indexed",epoch,input,DEPTH)!=got:
            fail("repeat");return
        for j in range(got.size()):
            var ref:float=expected[start*6+j]
            @warning_ignore("integer_division")
            var axis:int=(start+j/6)*3+j%3
            var delta:float=ref-got[j] if j%6<3 else got[j]-ref
            var before:float=ref-coarse[j] if j%6<3 else coarse[j]-ref
            var cap:float=slack[axis]
            if not is_finite(got[j]) or not is_finite(coarse[j]) or delta<0.0 or before<0.0 or delta>cap/256.0+1e-9 or before>cap+1e-9 or delta>before+1e-9:
                fail("exact enclosure/slack field "+str(start*6+j)+" delta="+str(delta)+" coarse="+str(before)+" cap="+str(cap));return
            max_excess=maxf(max_excess,delta)
            max_coarse=maxf(max_coarse,before)
            if before-delta>1e-9:
                improved+=1
            checked+=1
    var hidden:=rows.slice(57856*37,57857*37)
    var h:PackedFloat64Array=bridge.call("quadratic_affine_bounds_indexed",epoch,hidden,DEPTH)
    if h.size()!=6 or h[4]<2.0 or h[4]>2.000001:
        fail("interior excursion");return
    var deep:PackedFloat64Array=bridge.call("quadratic_affine_bounds_indexed",epoch,hidden,6)
    if deep.size()!=6 or deep[4]<2.0 or deep[4]>2.000001:
        fail("max depth");return
    var one:=rows.slice(0,37)
    for d in [-1,7]:
        if not bridge.call("quadratic_affine_bounds_indexed",epoch,one,d).is_empty():
            fail("invalid depth");return
    for x in [-1.0,28934.0,0.5,NAN,INF]:
        var bad:=one.duplicate()
        bad[0]=x
        if not bridge.call("quadratic_affine_bounds_indexed",epoch,bad,DEPTH).is_empty():
            fail("invalid ordinal");return
    for x in [NAN,INF,-INF,10001.0]:
        var bad:=one.duplicate()
        bad[13]=x
        if not bridge.call("quadratic_affine_bounds_indexed",epoch,bad,DEPTH).is_empty():
            fail("invalid coefficient");return
    var huge:=rows.slice(57858*37,57859*37)
    huge[1]=10000.0
    if not bridge.call("quadratic_affine_bounds_indexed",epoch,huge,DEPTH).is_empty():
        fail("domain");return
    var oversize:=PackedFloat64Array()
    oversize.resize(4097*37)
    for bad in [PackedFloat64Array(),one.slice(0,36),oversize]:
        if not bridge.call("quadratic_affine_bounds_indexed",epoch,bad,DEPTH).is_empty():
            fail("malformed");return
    var good:PackedFloat64Array=bridge.call("quadratic_affine_bounds_indexed",epoch,one,DEPTH)
    var mixed:=one.duplicate()
    mixed.append_array(huge)
    if good.size()!=6 or not bridge.call("quadratic_affine_bounds_indexed",epoch,mixed,DEPTH).is_empty() or bridge.call("quadratic_affine_bounds_indexed",epoch,one,DEPTH)!=good:
        fail("atomic reject");return
    if improved<=0 or not bridge.call("clear_geometry",epoch) or not bridge.call("quadratic_affine_bounds_indexed",epoch,one,DEPTH).is_empty():
        fail("improvement or stale epoch");return
    print("APEX_QUADRATIC_BRIDGE "+JSON.stringify({"status":"PASS","rows":ROWS,"fields_per_depth":checked,"depths":[0,DEPTH],"improved_fields":improved,"max_coarse_excess":max_coarse,"max_refined_excess":max_excess,"invalid_depths":2,"invalid_ordinals":5,"invalid_coefficients":4,"invalid_domain":1,"malformed_batches":3,"atomic_reject":true,"repeat":true,"stale_epoch":true,"interior_excursion":true,"query_us":elapsed}))
    quit(0)
