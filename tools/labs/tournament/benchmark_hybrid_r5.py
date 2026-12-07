"""R5 binary64 filter vs exact-only control. All geometry, clocks and counters
remain identical. Full shadow certification is mandatory, not timed as speedup.
"""
import json, os, subprocess, sys, time, statistics
from pathlib import Path
p=Path(sys.argv[1]);exe=sys.argv[2]
d=Path(os.environ["APEX_TEMPORAL_EXPORT_DIR"]);files=sorted(d.glob("*.bin"))
assert len(files)==37
r4=json.loads((p/"hybrid-r4-result.json").read_text())
assert r4["status"]=="PASS" and r4["winner"]=="bucket"
ref=json.loads((p/"hybrid-r4-0-bucket.json").read_text())
assert len(ref)==37 and all(x["compatible"] and x["independent_witness"] for x in ref)
key=lambda x:(x["weather"],x["index"])
def stable(x):return {k:v for k,v in x.items() if k not in ("build_us","query_us")}
expected={key(x["case"]):(stable(x["case"]),x["stats"]) for x in ref}
def extract(text,prefix):
    rows=[json.loads(l.split(" ",1)[1]) for l in text.splitlines() if l.startswith(prefix+" ")]
    assert len(rows)==len({key(x) for x in rows})==37
    return {key(x):x for x in rows}
trials=[];previous={}
for i,mode in enumerate(("off","fast","fast","off","shadow")):
    log=p/f"hybrid-r5-{i}-{mode}.log"
    env={**os.environ,"APEX_HYBRID_HINT":"bucket","APEX_HYBRID_FILTER":mode}
    t=time.perf_counter()
    with log.open("w") as f:
        q=subprocess.run([exe,*map(str,files)],env=env,stdout=f,stderr=subprocess.STDOUT,timeout=600)
    wall=(time.perf_counter()-t)*1000;q.check_returncode()
    txt=log.read_text();cases=extract(txt,"APEX_NATIVE_TEMPORAL_CASE");stats=extract(txt,"APEX_HYBRID_MESH_STATS");filters=extract(txt,"APEX_HYBRID_FILTER")
    assert set(cases)==set(stats)==set(filters)==set(expected)
    matched=0;bad=[]
    for k,x in cases.items():
        y=filters[k];s=stats[k]
        ok=(stable(x),s)==expected[k] and y["filter"]==mode and x["unresolved"]==0
        ok=ok and y["shadow_mismatches"]==0 and y["hits"]+y["fallbacks"]==s["interval_nodes"]
        if mode=="off":
            ok=ok and y["attempts"]==y["hits"]==y["shadow_checks"]==y["unsupported"]==0
        else:
            ok=ok and y["unsupported"]==0 and y["attempts"]==s["interval_nodes"]
            ok=ok and y["shadow_checks"]==(y["hits"] if mode=="shadow" else 0)
        matched+=bool(ok)
        if not ok:bad.append(dict(actual=x,stats=s,filter=y,expected=expected[k]))
    fields=("attempts","hits","fallbacks","shadow_checks","shadow_mismatches","unsupported","fast_ns","exact_ns")
    total={k:sum(x[k] for x in filters.values()) for k in fields}
    repeat={k:tuple(y[x] for x in fields if not x.endswith("_ns")) for k,y in filters.items()}
    deterministic=mode not in previous or previous[mode]==repeat
    previous[mode]=repeat
    trial=dict(mode=mode,trial=i,matched=matched,deterministic=deterministic,query_us=sum(x["query_us"] for x in cases.values()),build_us=sum(x["build_us"] for x in cases.values()),wall_ms=wall,filter=total)
    trials.append(trial)
    print("APEX_HYBRID_R5_TRIAL "+json.dumps(trial),flush=True)
    if bad:(p/f"hybrid-r5-{i}-mismatches.json").write_text(json.dumps(bad,indent=2))
# Every run retained, even if a comparison fails.
parity=all(x["matched"]==37 and x["deterministic"] for x in trials)
shadow=trials[-1]["filter"];fast=trials[1]["filter"]
parity=parity and shadow["shadow_checks"]==shadow["hits"]==fast["hits"]>0 and shadow["fallbacks"]==fast["fallbacks"]>0
med={m:statistics.median(x["query_us"] for x in trials if x["mode"]==m) for m in ("off","fast")}
wall={m:statistics.median(x["wall_ms"] for x in trials if x["mode"]==m) for m in ("off","fast")}
speed=med["off"]/med["fast"]
winner="fast" if parity and speed>=1.10 and wall["fast"]<wall["off"] else "off"
report=dict(status="PASS" if parity else "FAIL",scope="scalar filtered interval certificate, historical mesh replay only",winner=winner,median_query_us=med,median_wall_ms=wall,speedup=speed,hit_rate=fast["hits"]/fast["attempts"] if fast["attempts"] else 0,trials=trials)
(p/"hybrid-r5-result.json").write_text(json.dumps(report,indent=2)+"\n")
print("APEX_HYBRID_R5 "+json.dumps(report),flush=True)
assert parity,"R5 shadow or exact parity failed"
