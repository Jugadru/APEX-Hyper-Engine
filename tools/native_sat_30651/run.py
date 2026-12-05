#!/usr/bin/env python3
"""Compile and compare the isolated C++ SAT sample against the Godot reference."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
MODULE = ROOT / "game/experimental/hyper2/contact_triangle_angular_30651.gd"
REFINE = MODULE.with_name("contact_triangle_refine_30651.gd")
FLAGS = ["-std=c++17", "-O3", "-ffp-contract=off", "-fno-fast-math", "-fno-associative-math"]

def run(args, log, timeout, env=None):
    p = subprocess.run([str(a) for a in args], capture_output=True, text=True,
                       timeout=timeout, env=env)
    log.write_text(p.stdout + "\n" + p.stderr)
    print(p.stdout, end="")
    if p.stderr:
        print(p.stderr, end="")
    p.check_returncode()
    if any(x in p.stdout + p.stderr for x in ("SCRIPT ERROR:", "Parse Error:", "\nERROR:")):
        raise RuntimeError("Godot reported an error")
    return p.stdout

def record(text, marker):
    rows = [json.loads(s[len(marker):]) for s in text.splitlines() if s.startswith(marker)]
    if len(rows) != 1:
        raise RuntimeError("Missing or duplicate result: " + marker)
    return rows[0]

def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default="godot")
    p.add_argument("--cxx", default="g++")
    p.add_argument("--reference", type=Path, default=MODULE)
    p.add_argument("--refine", type=Path)
    p.add_argument("--output", type=Path, required=True)
    p.add_argument("--ccd", action="store_true")
    p.add_argument("--bvh", action="store_true")
    p.add_argument("--refit-bvh", action="store_true")
    p.add_argument("--degenerate", action="store_true")
    a = p.parse_args()
    out = a.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    source = a.reference.read_bytes()
    with tempfile.TemporaryDirectory(prefix="apex-native-sat-") as tmp:
        d = Path(tmp)
        (d / "project.godot").write_text('config_version=5\n[application]\nconfig/name="APEX Native SAT"\n[rendering]\nrenderer/rendering_method="gl_compatibility"\n')
        (d / "angular.gd").write_bytes(source)
        if b"res://experimental/hyper2/contact_triangle_refine_30651.gd" in source:
            target = d / "experimental/hyper2/contact_triangle_refine_30651.gd"
            target.parent.mkdir(parents=True)
            shutil.copyfile(a.refine or REFINE, target)
        shutil.copyfile(HERE / "export.gd", d / "export.gd")
        env = dict(os.environ, XDG_DATA_HOME=str(d/"data"), XDG_CACHE_HOME=str(d/"cache"), GODOT_SILENCE_ROOT_WARNING="1")
        godot_version = run([a.godot, "--version"], out/"godot-version.log", 10, env).strip()
        if godot_version != "4.7.2.stable.official.ed1daf0bf":
            raise RuntimeError("Unexpected Godot build: " + godot_version)
        compiler = run([a.cxx, "--version"], out/"compiler-version.log", 10).splitlines()[0]
        g = record(run([a.godot, "--headless", "--path", d, "--script", "res://export.gd"],
                       out/"godot.log", 90, env), "APEX_CPP_GODOT_REFERENCE ")
        corpus = d/"corpus.bin"
        if corpus.stat().st_size != 16384*36*8:
            raise RuntimeError("Unexpected corpus length")
        run([a.cxx, *FLAGS, HERE/"kernel.cpp", "-o", d/"kernel"], out/"compile.log", 60)
        c = record(run([d/"kernel", corpus], out/"cpp.log", 30), "APEX_CPP_KERNEL ")
        if not (g["cases"] == 4096 and g["rows"] == c["rows"] == c["exact_equal"] ==
                c["decision_equal"] == 16384 and c["nan_equal"] == 4096 and
                c["max_error"] == 0 and g["checksum"] == c["checksum"] and
                len(g["times_us"]) == len(c["times_us"]) == 5):
            raise RuntimeError("Native SAT parity gate failed")
        result = {"status":"PASS","scope":"isolated synthetic SAT sampling only",
                  "godot_version":godot_version,"compiler":compiler,"flags":FLAGS,
                  "reference_sha256":hashlib.sha256(source).hexdigest(),
                  "corpus_sha256":hashlib.file_digest(corpus.open("rb"),"sha256").hexdigest(),
                  "gdscript":g,"cpp":c,"median_gdscript_us":statistics.median(g["times_us"]),
                  "median_cpp_us":statistics.median(c["times_us"])}
        result["speedup"]=result["median_gdscript_us"]/max(1,result["median_cpp_us"])
        (out/"result.json").write_text(json.dumps(result,indent=2)+"\n")
        print("APEX_NATIVE_SAT_PARITY "+json.dumps(result))
        if a.ccd:
            run_ccd(a, d, out, env, godot_version, compiler, source)
        if a.bvh:
            run_bvh(a, d, out, env, godot_version, compiler, source)
        if a.refit_bvh:
            run_refit(a, d, out, env, godot_version, compiler, source)
        if a.degenerate:
            run_degenerate(a, d, out, env, godot_version, compiler, source)


def run_ccd(a, d, out, env, godot_version, compiler, source):
    shutil.copyfile(HERE/"ccd_export.gd", d/"ccd_export.gd")
    shutil.copyfile(HERE/"ccd_motion.json", d/"ccd_motion.json")
    g = record(run([a.godot,"--headless","--path",d,"--script","res://ccd_export.gd"],
                   out/"ccd-godot.log",180,env),"APEX_GODOT_CCD ")
    corpus=d/"ccd.bin"
    if g["fixed"]!=42 or g["random"]!=256 or g["historical"]!=44 or g["rows"]!=342:
        raise RuntimeError("CCD corpus inventory mismatch")
    if corpus.stat().st_size != 342*40*8:
        raise RuntimeError("CCD binary size mismatch")
    run([a.cxx,*FLAGS,HERE/"ccd.cpp","-o",d/"ccd"],out/"ccd-compile.log",60)
    c=record(run([d/"ccd",corpus],out/"ccd-cpp.log",30),"APEX_CPP_CCD ")
    if not (g["rows"]==c["rows"]==c["matched"]==342 and
            g["statuses"]==c["statuses"] and all(n>0 for n in g["statuses"]) and
            g["nodes"]==c["nodes"] and g["checksum"]==c["checksum"] and
            len(g["times_us"])==len(c["times_us"])==5):
        raise RuntimeError("Native CCD parity gate failed")
    result={"status":"PASS","scope":"isolated triangle CCD; not full-mesh BVH or game integration",
            "godot_version":godot_version,"compiler":compiler,"flags":FLAGS,
            "reference_sha256":hashlib.sha256(source).hexdigest(),
            "corpus_sha256":hashlib.sha256(corpus.read_bytes()).hexdigest(),
            "gdscript":g,"cpp":c,"median_gdscript_us":statistics.median(g["times_us"]),
            "median_cpp_us":statistics.median(c["times_us"])}
    result["speedup"]=result["median_gdscript_us"]/max(1,result["median_cpp_us"])
    (out/"ccd-result.json").write_text(json.dumps(result,indent=2)+"\n")
    print("APEX_NATIVE_CCD_PARITY "+json.dumps(result))

def run_bvh(a, d, out, env, godot_version, compiler, source):
    target = d/"experimental/hyper2"
    target.mkdir(parents=True, exist_ok=True)
    (target/MODULE.name).write_bytes(source)
    shutil.copyfile(a.refine or REFINE, target/REFINE.name)
    bvh_source = MODULE.with_name("contact_triangle_bvh_30651.gd")
    shutil.copyfile(bvh_source, target/bvh_source.name)
    shutil.copyfile(HERE/"bvh_export.gd", d/"bvh_export.gd")
    g=record(run([a.godot,"--headless","--path",d,"--script","res://bvh_export.gd"],
                 out/"bvh-godot.log",180,env),"APEX_GODOT_BVH ")
    corpus=d/"bvh.bin"
    run([a.cxx,*FLAGS,HERE/"bvh.cpp","-o",d/"bvh"],out/"bvh-compile.log",60)
    c=record(run([d/"bvh",corpus],out/"bvh-cpp.log",60),"APEX_CPP_BVH ")
    if not (g["cases"]==c["cases"]==c["matched"]==12 and
            g["large_faces_each"]==28928 and g["total"]>=28928**2 and
            g["statuses"]==c["statuses"]==[2,2,1,7,0] and
            all(g[k]==c[k] for k in ("total","culled","pairs","visits","checksum")) and
            g["total"]==g["culled"]+g["pairs"] and
            len(g["times_us"])==len(c["times_us"])==3):
        raise RuntimeError("Native BVH broad-phase parity gate failed")
    result={"status":"PASS","scope":"fresh swept-box BVH broad phase only; synthetic meshes, not temporal first contact",
            "godot_version":godot_version,"compiler":compiler,"flags":FLAGS,
            "reference_sha256":hashlib.sha256(bvh_source.read_bytes()).hexdigest(),
            "corpus_sha256":hashlib.sha256(corpus.read_bytes()).hexdigest(),
            "gdscript":g,"cpp":c,"median_gdscript_us":statistics.median(g["times_us"]),
            "median_cpp_us":statistics.median(c["times_us"])}
    result["speedup"]=result["median_gdscript_us"]/max(1,result["median_cpp_us"])
    (out/"bvh-result.json").write_text(json.dumps(result,indent=2)+"\n")
    print("APEX_NATIVE_BVH_PARITY "+json.dumps(result))

def run_refit(a, d, out, env, godot_version, compiler, source):
    target = d/"experimental/hyper2"
    target.mkdir(parents=True, exist_ok=True)
    (target/MODULE.name).write_bytes(source)
    shutil.copyfile(a.refine or REFINE, target/REFINE.name)
    bvh_source = MODULE.with_name("contact_triangle_bvh_30651.gd")
    shutil.copyfile(bvh_source, target/bvh_source.name)
    shutil.copyfile(HERE/"refit_export.gd", d/"refit_export.gd")
    g=record(run([a.godot,"--headless","--path",d,"--script","res://refit_export.gd"],
                 out/"refit-godot.log",180,env),"APEX_GODOT_REFIT ")
    corpus=d/"refit.bin"
    run([a.cxx,*FLAGS,HERE/"refit.cpp","-o",d/"refit"],out/"refit-compile.log",60)
    c=record(run([d/"refit",corpus],out/"refit-cpp.log",60),"APEX_CPP_REFIT ")
    if not (g["cases"]==g["matched"]==g["immutable"]==c["cases"]==c["matched"]==8 and
            c["invalid_pass"]==9 and c["large"]==1 and c["exhaustive"]>=5 and
            all(g[k]==c[k] for k in ("pairs","total","nodes")) and
            g["total"]>=28928**2 and len(c["rebuild_us"])==len(c["refit_us"])==5):
        raise RuntimeError("Native BVH refit parity gate failed")
    result={"status":"PASS","scope":"synthetic precomputed guarded boxes; tree build/refit only for timings",
            "godot_version":godot_version,"compiler":compiler,"flags":FLAGS,
            "reference_sha256":hashlib.sha256(bvh_source.read_bytes()).hexdigest(),
            "corpus_sha256":hashlib.sha256(corpus.read_bytes()).hexdigest(),
            "gdscript":g,"cpp":c,"median_rebuild_us":statistics.median(c["rebuild_us"]),
            "median_refit_us":statistics.median(c["refit_us"])}
    result["speedup"]=result["median_rebuild_us"]/max(1,result["median_refit_us"])
    (out/"refit-result.json").write_text(json.dumps(result,indent=2)+"\n")
    print("APEX_NATIVE_REFIT_PARITY "+json.dumps(result))

def run_degenerate(a, d, out, env, godot_version, compiler, source):
    target=d/"experimental/hyper2"
    target.mkdir(parents=True,exist_ok=True)
    (target/MODULE.name).write_bytes(source)
    shutil.copyfile(a.refine or REFINE,target/REFINE.name)
    bvh_source=MODULE.with_name("contact_triangle_bvh_30651.gd")
    shutil.copyfile(bvh_source,target/bvh_source.name)
    shutil.copyfile(HERE/"degenerate_export.gd",d/"degenerate_export.gd")
    gt=run([a.godot,"--headless","--path",d,"--script","res://degenerate_export.gd"],out/"degenerate-godot.log",120,env)
    g=record(gt,"APEX_GODOT_DEGENERATE_PAIRS ")
    pair=d/"degenerate-pairs.bin"
    meshes=d/"degenerate-meshes.bin"
    if pair.stat().st_size!=148*40*8 or not(g["rows"]==148 and g["fixed"]==14 and g["random"]==128 and g["invalid"]==6):
        raise RuntimeError("Degenerate corpus inventory mismatch")
    run([a.cxx,*FLAGS,HERE/"degenerate_test.cpp","-o",d/"degenerate"],out/"degenerate-compile.log",60)
    ct=run([d/"degenerate",pair,meshes],out/"degenerate-cpp.log",60)
    c=record(ct,"APEX_NATIVE_DEGENERATE_PAIRS ")
    if not(g["rows"]==c["rows"]==c["matched"]==148 and g["statuses"]==c["statuses"] and
           g["statuses"][:2]==[5,1] and all(x>0 for x in g["statuses"][2:4]) and
           g["statuses"][4]==0 and g["nodes"]==c["nodes"]):
        raise RuntimeError("Degenerate pair parity failed")
    refs=[json.loads(x.split(" ",1)[1]) for x in gt.splitlines() if x.startswith("APEX_GODOT_DEGENERATE_MESH ")]
    rows=[json.loads(x.split(" ",1)[1]) for x in ct.splitlines() if x.startswith("APEX_NATIVE_TEMPORAL_CASE ")]
    assert len(refs)==len(rows)==144 and [x["index"] for x in refs]==[x["index"] for x in rows]==list(range(1,145))
    fields=("status","lower_s","upper_s","legacy_lower_s","witness_pair","total","excluded","tested","separated","unresolved","legacy_unresolved","refined_separated","refinement_nodes","witnesses","node_visits","seed_checks","seed_valid","degenerate_tested")
    raw_fields=("pair","begin_s","end_s","lower_s","upper_s","nodes","applied","degenerate")
    for x,r in zip(rows,refs):
        for key in fields:
            assert x[key]==r[key],(x["index"],key,x[key],r[key])
        assert len(x["uncertain_pairs"])==len(r["uncertain_pairs"])
        for u,v in zip(x["uncertain_pairs"],r["uncertain_pairs"]):
            assert all(u[k]==v[k] for k in raw_fields),(x["index"],u,v)
            ref=v["refinement"]
            assert u["refinement_nodes"]==(ref["nodes"] if ref["status"]=="NO_CONTACT" else ref.get("refinement_nodes",0))
            assert not(u["degenerate"] and u["applied"])
        assert x["excluded"]+x["tested"]==x["total"]
        assert x["separated"]+x["unresolved"]+x["witnesses"]==x["tested"]
    assert sum(x["degenerate_tested"] for x in rows)>0
    assert rows[2]["status"]=="UNRESOLVED" and rows[2]["witnesses"]==0
    assert rows[5]["status"]=="UNRESOLVED" and rows[5]["refined_separated"]==0
    assert rows[-2]["status"]==rows[-1]["status"]=="CONTACT_BRACKET" and not rows[-2]["seed_valid"] and rows[-1]["seed_valid"]
    result=dict(status="PASS",scope="degenerate separation-only pair path and flat temporal mesh integration",
                pair_cases=148,pair_matched=c["matched"],mesh_cases=144,mesh_matched=144,mesh_fields=len(fields),
                pair_statuses=c["statuses"],pair_nodes=c["nodes"],
                degenerate_tested=sum(x["degenerate_tested"] for x in rows),
                mesh_unresolved=sum(x["unresolved"] for x in rows),
                pair_sha256=hashlib.sha256(pair.read_bytes()).hexdigest(),
                mesh_sha256=hashlib.sha256(meshes.read_bytes()).hexdigest(),godot_version=godot_version,compiler=compiler,flags=FLAGS)
    (out/"degenerate-result.json").write_text(json.dumps(result,indent=2)+"\n")
    print("APEX_NATIVE_DEGENERATE_PARITY "+json.dumps(result))

if __name__ == "__main__":
    main()
