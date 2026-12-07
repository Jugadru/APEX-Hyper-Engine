"""R4 isolated policy shootout, equal certification contracts, same runner.
Different split points may change bracket values, IDs and counts, not correctness.
R3 instrumented bucket must remain exactly equivalent to the frozen R1/R3 evidence.
"""
import json, os, subprocess, sys, time, statistics, math
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"native_sat_30651"))
from verify_temporal_components import independent, load_motion
p=Path(sys.argv[1]);exe=sys.argv[2]
d=Path(os.environ["APEX_TEMPORAL_EXPORT_DIR"]);files=sorted(d.glob("*.bin"))
assert len(files)==37
ref=json.loads((p/"temporal-component-result.json").read_text())
native=json.loads((p/"hybrid-native-mesh-result.json").read_text())
assert ref["status"]==native["status"]=="PASS"
key=lambda x:(x["weather"],x["index"])
expected={key(x):x for x in ref["rows"]}
original={key(x):x for x in native["rows"]}
assert len(expected)==len(original)==37 and set(expected)==set(original)
def extract(text,prefix):
    rows=[json.loads(l.split(" ",1)[1]) for l in text.splitlines() if l.startswith(prefix+" ")]
    assert len(rows)==len({key(x) for x in rows})==37
    return {key(x):x for x in rows}
def stable(x):
    return {k:v for k,v in x.items() if k not in ("build_us","query_us","hybrid_stats","compatible","independent_witness")}
seen={};trials=[]
for i,mode in enumerate(("bucket","direct","legacy","legacy","direct","bucket")):
    log=p/f"hybrid-r4-{i}-{mode}.log";env={**os.environ,"APEX_HYBRID_HINT":mode}
    t=time.perf_counter()
    with log.open("w") as f:
        run=subprocess.run([exe,*map(str,files)],env=env,stdout=f,stderr=subprocess.STDOUT,timeout=600)
    wall=(time.perf_counter()-t)*1000
    run.check_returncode()
    text=log.read_text();cases=extract(text,"APEX_NATIVE_TEMPORAL_CASE");stats=extract(text,"APEX_HYBRID_MESH_STATS");profile=extract(text,"APEX_HYBRID_PROFILE")
    assert set(cases)==set(stats)==set(profile)==set(expected)
    matches=0;witnesses=0;rows=[]
    for k,x in sorted(cases.items()):
        r=expected[k];old=original[k];s=stats[k];pr=profile[k]
        ok=x["status"]=="CONTACT_BRACKET" and 0<=x["lower_s"]<=x["upper_s"]<=.2 and x["upper_s"]-x["lower_s"]<2e-6
        ok=ok and x["lower_s"]<=r["upper_s"] and r["lower_s"]<=x["upper_s"] and abs(x["upper_s"]-r["upper_s"])<2e-6
        ok=ok and x["lower_s"]<=old["upper_s"] and old["lower_s"]<=x["upper_s"] and abs(x["upper_s"]-old["upper_s"])<2e-6
        ok=ok and x["total"]==r["total"]==836829184 and x["excluded"]+x["tested"]==x["total"] and x["separated"]+x["unresolved"]+x["witnesses"]==x["tested"] and x["unresolved"]==0
        ok=ok and x["tested"]+x["seed_checks"]<=100000 and x["node_visits"]<=2000000
        ok=ok and pr["mode"]==mode and pr["calls"]==x["tested"]+x["seed_checks"]-x["degenerate_tested"] and pr["root_excluded"]<=pr["calls"]
        if mode=="bucket":
            ok=ok and stable(x)==stable(old) and s==old["hybrid_stats"] and pr["legacy_calls"]==0
        elif mode=="direct":
            ok=ok and s["raw"]==s["refined"]==s["proposal_unresolved"]==pr["legacy_calls"]==pr["hint_calls"]==0
        else:
            ok=ok and s["raw"]==s["refined"]==s["proposal_unresolved"]==0 and pr["legacy_calls"]==pr["hint_calls"]
        certified=False
        if x["status"]=="CONTACT_BRACKET":
            f=d/f'{x["weather"]}_{x["index"]:02d}.bin'
            certified=bool(independent(load_motion(f)(x["witness_pair"]),x["upper_s"]))
        witnesses+=certified;matches+=bool(ok and certified)
        rows.append(dict(case=x,stats=s,profile=pr,compatible=bool(ok and certified),independent_witness=certified))
    deterministic=[(stable(x["case"]),x["stats"],{k:v for k,v in x["profile"].items() if not k.endswith("_ns")}) for x in rows]
    repeat=mode not in seen or seen[mode]==deterministic
    seen[mode]=deterministic
    (p/f"hybrid-r4-{i}-{mode}.json").write_text(json.dumps(rows,indent=2))
    query=sum(x["query_us"] for x in cases.values());build=sum(x["build_us"] for x in cases.values())
    phase={k:sum(x[k] for x in profile.values()) for k in ("prep_ns","separator_ns","proposal_ns","witness_ns","calls","root_excluded","hint_calls","hint_used","legacy_calls","witness_calls")}
    trial=dict(mode=mode,trial=i,passed=matches,witnesses=witnesses,repeat_equal=repeat,query_us=query,build_us=build,wall_ms=wall,raw=sum(x["raw"] for x in stats.values()),interval_nodes=sum(x["interval_nodes"] for x in stats.values()),phase=phase)
    trials.append(trial);print("APEX_HYBRID_R4_TRIAL "+json.dumps(trial),flush=True)
# Alternatives may fail the unchanged contract; do not mask failures or promote them.
med={}
for mode in ("bucket","direct","legacy"):
    x=[t for t in trials if t["mode"]==mode]
    med[mode]=dict(status="PASS" if len(x)==2 and all(t["passed"]==t["witnesses"]==37 and t["repeat_equal"] for t in x) else "FAIL",median_query_us=statistics.median(t["query_us"] for t in x),median_wall_ms=statistics.median(t["wall_ms"] for t in x))
baseline=med["bucket"]["median_query_us"]
for mode,v in med.items():v["speedup"]=baseline/v["median_query_us"]
eligible=[m for m in ("direct","legacy") if med[m]["status"]=="PASS" and med[m]["speedup"]>=1.10 and med[m]["median_wall_ms"]<med["bucket"]["median_wall_ms"]]
winner=min(eligible,key=lambda m:med[m]["median_query_us"]) if eligible else "bucket"
report=dict(status="PASS" if med["bucket"]["status"]=="PASS" else "FAIL",scope="policy experiment, not promotion; candidate FAIL preserved",winner=winner,minimum_speedup=1.10,methods=med,trials=trials)
(p/"hybrid-r4-result.json").write_text(json.dumps(report,indent=2)+"\n")
print("APEX_HYBRID_R4 "+json.dumps(report),flush=True)
assert report["status"]=="PASS","R3 bucket instrumentation regression"
