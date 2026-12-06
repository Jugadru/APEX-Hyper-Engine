"""Same-run R1/R2 full mesh benchmark. No new acceptance thresholds or geometry changes."""
import json, os, subprocess, sys, time, statistics
from pathlib import Path
p=Path(sys.argv[1]);r1,r2=sys.argv[2:]
d=Path(os.environ["APEX_TEMPORAL_EXPORT_DIR"]);files=sorted(d.glob("*.bin"))
assert len(files)==37
ref=json.loads((p/"hybrid-native-mesh-result.json").read_text())
assert ref["status"]=="PASS" and ref["passed"]==ref["independent_witnesses"]==37
def parse(text):
    cases=[json.loads(l.split(" ",1)[1]) for l in text.splitlines() if l.startswith("APEX_NATIVE_TEMPORAL_CASE ")]
    stats=[json.loads(l.split(" ",1)[1]) for l in text.splitlines() if l.startswith("APEX_HYBRID_MESH_STATS ")]
    assert len(cases)==len(stats)==37
    keys=lambda x:(x["weather"],x["index"])
    assert len(set(map(keys,cases)))==37 and set(map(keys,cases))==set(map(keys,stats))
    by={keys(x):x for x in stats}
    stable=[]
    for x in cases:
        assert x["status"]=="CONTACT_BRACKET" and x["unresolved"]==0
        stable.append({**{k:v for k,v in x.items() if k not in ("build_us","query_us")},"stats":by[keys(x)]})
    return stable, sum(x["query_us"] for x in cases),sum(x["build_us"] for x in cases)
reference,_,_=parse((p/"hybrid-native-mesh.log").read_text())
trials=[]
# Alternating order to reduce thermal/load drift; each candidate runs twice.
for i,exe in enumerate([r1,r2,r2,r1]):
    name="R1" if exe==r1 else "R2"
    log=p/f"hybrid-opt-{i}-{name}.log"
    t=time.perf_counter()
    with log.open("w") as f:
        q=subprocess.run([exe,*map(str,files)],stdout=f,stderr=subprocess.STDOUT,timeout=600)
    elapsed=(time.perf_counter()-t)*1000
    q.check_returncode()
    stable,query,build=parse(log.read_text())
    # Exact equality of all non-timing outputs, including pair IDs, brackets,
    # counts, raw proposals, interval nodes and unresolved records.
    matches=sum(a==b for a,b in zip(stable,reference))
    row=dict(method=name,trial=i,matched=matches,query_us=query,build_us=build,wall_ms=elapsed)
    trials.append(row);print("APEX_HYBRID_OPT_TRIAL "+json.dumps(row),flush=True)
    if matches!=37:
        (p/"hybrid-opt-mismatch.json").write_text(json.dumps([dict(actual=a,expected=b) for a,b in zip(stable,reference) if a!=b],indent=2))
        break
med={k:statistics.median(x["query_us"] for x in trials if x["method"]==k) for k in ("R1","R2") if any(x["method"]==k for x in trials)}
parity=len(trials)==4 and all(x["matched"]==37 for x in trials)
report=dict(status="PASS" if parity else "FAIL",scope="same-run 37-case native query benchmark; no live runtime claim",parity=parity,median_query_us=med,speedup=med["R1"]/med["R2"] if len(med)==2 and med["R2"]>0 else None,trials=trials)
(p/"hybrid-opt-result.json").write_text(json.dumps(report,indent=2)+"\n")
print("APEX_HYBRID_OPT "+json.dumps(report),flush=True)
assert parity,"R2 parity failed"
