# GEO-04: replay original short-window geometry via actual native extension.
# The source export is the existing Godot audit, not generated substitute meshes.
extends SceneTree
const FACES=28928
const GROUPS=98
const TOTAL=836829184
func _initialize()->void:
    call_deferred("run")
func fail(message:String)->void:
    printerr("APEX_GEO_REAL_FAIL "+message)
    quit(1)
func mesh(data:PackedFloat64Array,start:int)->Dictionary:
    if start+4+GROUPS+15*FACES>data.size():
        return {}
    if data[start]!=GROUPS or data[start+1]!=FACES or data[start+2]!=18988 or data[start+3]!=288:
        return {}
    var counts:=data.slice(start+4,start+4+GROUPS)
    var sum_faces:int=0
    for n in counts:
        if not is_finite(n) or n<1 or n>FACES or floor(n)!=n:
            return {}
        sum_faces+=int(n)
    if sum_faces!=FACES:
        return {}
    var offset:int=start+4+GROUPS
    return {"counts":counts,"triangles":data.slice(offset,offset+9*FACES),"next":offset+15*FACES}
func motion(data:PackedFloat64Array,second:bool)->PackedFloat64Array:
    var m:=PackedFloat64Array()
    var one:=PackedFloat64Array()
    one.resize(13)
    if second:
        for i in range(9):
            one[i]=data[4+i]
    for i in range(3):
        one[9+i]=data[(16 if second else 13)+i]
    one[12]=data[3]
    for g in range(GROUPS):
        m.append_array(one)
    return m
func run()->void:
    var dir:String=OS.get_environment("APEX_COMPONENT_EXPORT_DIR")
    if dir.is_empty() or not ClassDB.class_exists("ApexCcdBridge"):
        fail("missing corpus or extension");return
    var bridge:Object=ClassDB.instantiate("ApexCcdBridge")
    if bridge==null or bridge.call("forest_contract_version")!=1:
        fail("contract");return
    var cases:int=0
    var total_pairs:int=0
    var total_culled:int=0
    var total_candidates:int=0
    var total_reused:int=0
    var previous_epoch:int=-1
    for weather in ["dry","wet"]:
        for index in range(1,20 if weather=="dry" else 19):
            var name:String="%s_%02d" % [weather,index]
            var path:String=dir.path_join(name+".bin")
            if not FileAccess.file_exists(path):
                fail("missing "+name);return
            var raw:=FileAccess.get_file_as_bytes(path)
            if raw.size()%8!=0:
                fail("alignment "+name);return
            var data:=raw.to_float64_array()
            if data.size()<19 or data[0]!=3065102 or data[1]!=(0 if weather=="dry" else 1) or data[2]!=index or not is_finite(data[3]) or data[3]<0 or data[3]>0.0001:
                fail("header "+name);return
            var a:Dictionary=mesh(data,19)
            if a.is_empty():
                fail("mesh A "+name);return
            var b:Dictionary=mesh(data,int(a.next))
            if b.is_empty() or a.counts!=b.counts:
                fail("mesh B "+name);return
            var pos:int=b.next
            if pos>=data.size():
                fail("missing pairs "+name);return
            var n:float=data[pos]
            if not is_finite(n) or n<0 or n>100000 or floor(n)!=n or data.size()!=pos+1+2*int(n):
                fail("pair accounting "+name);return
            var expected:=PackedFloat64Array()
            var last_a:int=-1
            var last_b:int=-1
            for k in range(int(n)):
                var x:float=data[pos+1+2*k]
                var y:float=data[pos+2+2*k]
                if not is_finite(x) or not is_finite(y) or floor(x)!=x or floor(y)!=y or x<0 or x>=FACES or y<0 or y>=FACES or x<last_a or (x==last_a and y<=last_b):
                    fail("invalid pair "+name);return
                expected.append(x)
                expected.append(y+FACES)
                last_a=int(x);last_b=int(y)
            var coords:PackedFloat64Array=a.triangles
            coords.append_array(b.triangles)
            var start:=Time.get_ticks_usec()
            var epoch:int=bridge.call("upload_geometry",coords)
            if epoch<=previous_epoch or bridge.call("geometry_count",epoch)!=2*FACES:
                fail("upload "+name);return
            if previous_epoch>0 and bridge.call("geometry_count",previous_epoch)!=-1:
                fail("stale epoch "+name);return
            previous_epoch=epoch
            if not bridge.call("configure_forest",epoch,a.counts,b.counts):
                fail("forest "+name);return
            var build_us:int=Time.get_ticks_usec()-start
            var ma:=motion(data,false)
            var mb:=motion(data,true)
            start=Time.get_ticks_usec()
            var got:PackedFloat64Array=bridge.call("forest_candidates",epoch,ma,mb,100000,2000000)
            var query_us:int=Time.get_ticks_usec()-start
            if got.size()!=9+expected.size() or got[0]!=3 or got[1]!=TOTAL or got[2]+got[8]!=TOTAL or got[8]!=n or got.slice(9)!=expected:
                fail("candidate mismatch "+name);return
            start=Time.get_ticks_usec()
            var repeat:PackedFloat64Array=bridge.call("forest_candidates",epoch,ma,mb,100000,2000000)
            var repeat_us:int=Time.get_ticks_usec()-start
            var stats:PackedFloat64Array=bridge.call("forest_cache_stats",epoch)
            if repeat.size()!=got.size() or repeat.slice(0,5)!=got.slice(0,5) or repeat.slice(8)!=got.slice(8) or repeat[5]!=0 or repeat[6]!=196 or repeat[7]!=0 or stats!=PackedFloat64Array([0,196,0,57856]):
                fail("repeat/cache "+name);return
            cases+=1
            total_pairs+=int(got[1])
            total_culled+=int(got[2])
            total_candidates+=int(got[8])
            total_reused+=int(stats[3])
            print("APEX_GEO_REAL_CASE "+JSON.stringify({"weather":weather,"index":index,"triangles":57856,"components":196,"candidates":int(n),"total":int(got[1]),"culled":int(got[2]),"repeat_reused":int(stats[3]),"build_us":build_us,"query_us":query_us,"repeat_us":repeat_us}))
    if cases!=37 or total_pairs!=30962679808 or total_culled!=30962628854 or total_candidates!=50954 or total_reused!=2140672:
        fail("frozen totals");return
    if not bridge.call("clear_geometry",previous_epoch) or not bridge.call("forest_cache_stats",previous_epoch).is_empty():
        fail("cleanup");return
    print("APEX_GEO_REAL "+JSON.stringify({"status":"PASS","cases":cases,"total":total_pairs,"culled":total_culled,"candidates":total_candidates,"repeat_reused":total_reused,"scope":"original mesh short-window broad phase only"}))
    quit(0)
