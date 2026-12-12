# GEO-05B1: audit actual model node pivots and affine motion.
# This is a controlled presentation audit, not live collision authority.
extends SceneTree
const Car=preload("res://scripts/car_model_3d.gd")
const Track=preload("res://scripts/track_3d.gd")
func _initialize()->void:
    call_deferred("run")
func fail(message:String)->void:
    printerr("APEX_JOINT_FAIL "+message)
    quit(1)
func vec(v:Vector3)->Array:
    return [float(v.x),float(v.y),float(v.z)]
func xf(t:Transform3D)->Array:
    return [vec(t.basis.x),vec(t.basis.y),vec(t.basis.z),vec(t.origin)]
func collect(n:Node3D,parts:Array)->void:
    if n is MeshInstance3D and n.mesh!=null:
        parts.append(n)
    for child in n.get_children():
        if child is Node3D:
            collect(child,parts)
func kind(model:Node3D,node:Node3D,links:Array)->Dictionary:
    for i in range(links.size()):
        if node==links[i].node:
            return {"kind":"link","index":i}
    for i in range(model.wheel_spins.size()):
        var spin:Node3D=model.wheel_spins[i]
        if spin.is_ancestor_of(node):
            return {"kind":"wheel","index":i}
    if model.drs_flap.is_ancestor_of(node):
        return {"kind":"drs","index":0}
    if model.chassis.is_ancestor_of(node):
        return {"kind":"chassis","index":0}
    return {}
# Mesh-to-spin transform from the actual node chain, excluding spin itself.
func wheel_local(node:Node3D,spin:Node3D)->Transform3D:
    var t:=Transform3D.IDENTITY
    var cursor:Node3D=node
    while cursor!=spin:
        t=cursor.transform*t
        cursor=cursor.get_parent()
    return t
func wheel_sample(model:Node3D,parts:Array,inventory:Array,distance:float)->Dictionary:
    Track.apply_physical_wheels(model,distance)
    var rows:Array=[]
    for i in range(parts.size()):
        if inventory[i].kind!="wheel":continue
        var node:Node3D=parts[i]
        var values:=PackedFloat64Array()
        for v in node.mesh.get_faces():
            var world:Vector3=node.global_transform*v
            values.append(world.x);values.append(world.y);values.append(world.z)
        rows.append({"part":i,"world":Array(values)})
    return {"distance_mm":distance,"parts":rows}
# Actual authored chassis/DRS nodes, controlled simultaneous pose path.
func body_sample(model:Node3D,parts:Array,inventory:Array,u:float)->Dictionary:
    Track.apply_physical_attitude(model,{"pitch_rad":-0.014*u,"roll_rad":0.018*u,"heave_m":0.012*u})
    model.drs_flap.rotation.x=-0.48*u
    if not Track.apply_physical_linkage(model):return {}
    var rows:Array=[]
    for i in range(parts.size()):
        if inventory[i].kind not in ["chassis","drs","link"]:continue
        var node:Node3D=parts[i]
        var values:=PackedFloat64Array()
        for v in node.mesh.get_faces():
            var world:Vector3=node.global_transform*v
            values.append(world.x);values.append(world.y);values.append(world.z)
        var row:Dictionary={"part":i,"world":Array(values)}
        if inventory[i].kind=="link":
            var half:Vector3=Vector3.UP*float(inventory[i].height)*0.5
            row["inner"]=vec(node.global_transform*(-half))
            row["outer"]=vec(node.global_transform*half)
        rows.append(row)
    return {"u":u,"angles":[float(model.chassis.rotation.x),float(model.chassis.rotation.z),float(model.drs_flap.rotation.x)],"heave":float(model.chassis.position.y),"parts":rows}
func frame(model:Node3D,parts:Array,links:Array)->Dictionary:
    var rows:Array=[]
    for node in parts:
        var t:Transform3D=node.global_transform
        var faces:PackedVector3Array=node.mesh.get_faces()
        var values:=PackedFloat64Array()
        for v in faces:
            var world:Vector3=t*v
            if not world.is_finite():return {}
            values.append(world.x);values.append(world.y);values.append(world.z)
        rows.append({"transform":xf(t),"world":Array(values)})
    var wheels:Array=[]
    for spin in model.wheel_spins:
        var pivot:Node3D=spin.get_parent()
        wheels.append({"path":str(model.get_path_to(spin)),"mount":xf(pivot.global_transform),"spin":xf(spin.global_transform),"axis":vec(pivot.global_transform.basis.x.normalized()),"phase":float(spin.rotation.x)})
    var ends:Array=[]
    for link in links:
        var node:Node3D=link.node
        var half:Vector3=Vector3.UP*float(link.height)*0.5
        ends.append({"inner":vec(node.global_transform*(-half)),"outer":vec(node.global_transform*half),"expected_inner":vec(model.chassis.global_transform*Vector3(link.inner)),"expected_outer":vec(model.global_transform*Vector3(link.outer))})
    return {"parts":rows,"wheels":wheels,"links":ends,"chassis":xf(model.chassis.global_transform),"drs":xf(model.drs_flap.global_transform),"model":xf(model.global_transform)}
func run()->void:
    var path:String=OS.get_environment("APEX_JOINT_EXPORT")
    if path.is_empty():
        fail("export path");return
    var model:Node3D=Car.new("#e74d4d","",1)
    root.add_child(model)
    await process_frame
    if model.wheel_spins.size()!=4 or model.steering_pivots.size()!=2:
        fail("joint inventory");return
    var links:Array=Track.capture_physical_linkage(model)
    if links.size()!=8:
        fail("link inventory");return
    model.set_meta(Track.PHYSICAL_LINKAGE_META,links)
    Track.apply_physical_dimensions(model)
    Track.apply_physical_wheels(model,0.0)
    Track.apply_physical_attitude(model,{"pitch_rad":0.0,"roll_rad":0.0,"heave_m":0.0})
    if not Track.apply_physical_linkage(model):
        fail("neutral linkage");return
    var parts:Array=[]
    collect(model.chassis,parts)
    for spin in model.wheel_spins:
        collect(spin.get_parent(),parts)
    if parts.size()!=98:
        fail("component count");return
    var inventory:Array=[]
    var triangles:int=0
    var seen:Dictionary={}
    for node in parts:
        var label:String=str(model.get_path_to(node))
        var k:Dictionary=kind(model,node,links)
        var faces:PackedVector3Array=node.mesh.get_faces()
        if k.is_empty() or seen.has(label) or faces.is_empty() or faces.size()%3!=0:
            fail("mesh identity "+label);return
        seen[label]=true
        var local:=PackedFloat64Array()
        for v in faces:
            local.append(v.x);local.append(v.y);local.append(v.z)
        var entry:Dictionary={"path":label,"kind":k.kind,"index":k.index,"faces":int(faces.size()/3),"local":Array(local)}
        if k.kind=="wheel":
            var spin:Node3D=model.wheel_spins[int(k.index)]
            var t:Transform3D=wheel_local(node,spin)
            var spin_coords:=PackedFloat64Array()
            for v in faces:
                var q:Vector3=t*v
                spin_coords.append(q.x);spin_coords.append(q.y);spin_coords.append(q.z)
            entry["spin_local"]=Array(spin_coords)
        if k.kind in ["chassis","drs"]:
            var joint:Node3D=model.drs_flap if k.kind=="drs" else model.chassis
            var t:Transform3D=wheel_local(node,joint)
            var joint_coords:=PackedFloat64Array()
            for v in faces:
                var q:Vector3=t*v
                joint_coords.append(q.x);joint_coords.append(q.y);joint_coords.append(q.z)
            entry["body_local"]=Array(joint_coords)
        if k.kind=="link":
            var link:Dictionary=links[int(k.index)]
            entry["inner"]=vec(link.inner)
            entry["outer"]=vec(link.outer)
            entry["height"]=float(link.height)
        inventory.append(entry)
        triangles+=int(faces.size()/3)
    if triangles!=28928:
        fail("face inventory");return
    var states:Array=[frame(model,parts,links)]
    Track.apply_physical_wheels(model,185.0)
    Track.apply_physical_attitude(model,{"pitch_rad":0.0,"roll_rad":0.0,"heave_m":0.0})
    if not Track.apply_physical_linkage(model):
        fail("wheel linkage");return
    states.append(frame(model,parts,links))
    var wheel_samples:Array=[]
    for d in [0.0,46.25,92.5,138.75,185.0]:
        wheel_samples.append(wheel_sample(model,parts,inventory,d))
    if model.chassis.rotation_order!=EULER_ORDER_YXZ:
        fail("unexpected Euler convention");return
    var hinge:Array=vec(model.drs_flap.position)
    var body_samples:Array=[]
    for u in [0.0,0.25,0.5,0.75,1.0]:
        var sample:Dictionary=body_sample(model,parts,inventory,u)
        if sample.is_empty():
            fail("sample linkage");return
        body_samples.append(sample)
    Track.apply_physical_attitude(model,{"pitch_rad":-0.014,"roll_rad":0.018,"heave_m":0.012})
    if not Track.apply_physical_linkage(model):
        fail("loaded linkage");return
    model.drs_flap.rotation.x=-0.48
    states.append(frame(model,parts,links))
    for state in states:
        if state.is_empty():
            fail("invalid world vertex");return
    var out:=FileAccess.open(path,FileAccess.WRITE)
    if out==null:
        fail("write");return
    # Preserve enough decimal digits for binary64 reconstruction of source floats.
    out.store_string(JSON.stringify({"schema":3065106,"parts":inventory,"states":states,"distance_mm":185.0,"wheel_radius":Car.WHEEL_RADIUS,"wheel_samples":wheel_samples,"body_samples":body_samples,"drs_hinge":hinge}, "", false, true))
    out.flush()
    var error:int=out.get_error()
    out.close()
    if error!=OK:
        fail("write error");return
    print("APEX_JOINT_EXPORT "+JSON.stringify({"status":"PASS","components":98,"triangles":triangles,"wheel_axes":4,"steering_pivots":2,"links":8,"states":3}))
    model.queue_free()
    quit(0)
