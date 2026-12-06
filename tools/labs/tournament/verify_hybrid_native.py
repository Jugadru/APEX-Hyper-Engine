"""Full-native pair parity and full component traversal comparison; no live authority."""
import json, os, subprocess, sys, time
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"native_sat_30651"))
from verify_temporal_components import independent, load_motion
p=Path(sys.argv[1]); mode=sys.argv[2]; exe=sys.argv[3]
def save(name,r):
    (p/name).write_text(json.dumps(r,indent=2)+"\n")
    print("APEX_NATIVE_HYBRID "+json.dumps({k:v for k,v in r.items() if k!="rows"}),flush=True)
def pair():
    ref=json.loads((p/"hybrid-kernel-result.json").read_text())
    assert ref["status"]=="PASS" and len(ref["rows"])==58
    lines=(p/"hybrid-input.txt").read_text().splitlines()
    assert len(lines)==58
    data=[]
    for l,r in zip(lines,ref["rows"]):
        x=l.split();assert int(x[0])==r["id"]
        data.append(" ".join(x[:2]+[repr(r["hint"])]+x[2:]))
    t=time.perf_counter()
    out=subprocess.run([exe],input="\n".join(data)+"\n",text=True,capture_output=True,timeout=180)
    (p/"hybrid-native-pair.log").write_text(out.stdout+out.stderr);out.check_returncode()
    rows=[]
    for l,r in zip(out.stdout.splitlines(),ref["rows"]):
        i,s,lo,hi,n,e,f,s2,l2,h2,raw,refined,unresolved,nodes=l.split()
        assert int(i)==r["id"]
        lo,hi,l2,h2=map(float,(lo,hi,l2,h2))
        same=s==r["status"] and (s!="CONTACT_BRACKET" or (lo==r["lower_s"] and hi==r["upper_s"]))
        same=same and [int(n),int(e),int(f)]==[r["nodes"],r["excluded"],r["leafs"]]
        integrated=s2==r["status"] and (s2!="CONTACT_BRACKET" or (l2<=r["upper_s"] and r["lower_s"]<=h2 and h2-l2<2e-6 and abs(h2-r["upper_s"])<2e-6))
        rows.append(dict(id=int(i),parity=same,integrated=integrated,status=s2,lo=l2,hi=h2,raw=int(raw),refined=int(refined),proposal_unresolved=int(unresolved),nodes=int(nodes)))
    assert len(rows)==len(out.stdout.splitlines())==58
    report=dict(status="PASS" if all(x["parity"] and x["integrated"] for x in rows) else "FAIL",cases=58,parity=sum(x["parity"] for x in rows),integrated=sum(x["integrated"] for x in rows),elapsed_ms=(time.perf_counter()-t)*1000,rows=rows)
    save("hybrid-native-pair-result.json",report);assert report["status"]=="PASS"
def mesh():
    d=Path(os.environ["APEX_TEMPORAL_EXPORT_DIR"])
    files=sorted(d.glob("*.bin"))
    ref=json.loads((p/"temporal-component-result.json").read_text())
    assert ref["status"]=="PASS" and len(ref["rows"])==len(files)==37
    expected={(x["weather"],x["index"]):x for x in ref["rows"]}
    t=time.perf_counter()
    # Keep partial evidence on timeout; no synthetic completion or fallback.
    with (p/"hybrid-native-mesh.log").open("w") as log:
        proc=subprocess.run([exe,*map(str,files)],stdout=log,stderr=subprocess.STDOUT,timeout=600)
    txt=(p/"hybrid-native-mesh.log").read_text();print(txt,end="");proc.check_returncode()
    rows=[json.loads(l.split(" ",1)[1]) for l in txt.splitlines() if l.startswith("APEX_NATIVE_TEMPORAL_CASE ")]
    stats=[json.loads(l.split(" ",1)[1]) for l in txt.splitlines() if l.startswith("APEX_HYBRID_MESH_STATS ")]
    key=lambda x:(x["weather"],x["index"])
    assert len(rows)==len(stats)==37 and set(map(key,rows))==set(map(key,stats))==set(expected)
    by={key(x):x for x in stats}
    for x in rows:
        r=expected[key(x)]
        ok=x["status"]=="CONTACT_BRACKET" and 0<=x["lower_s"]<=x["upper_s"]<=.2 and x["upper_s"]-x["lower_s"]<2e-6
        ok=ok and x["lower_s"]<=r["upper_s"] and r["lower_s"]<=x["upper_s"] and abs(x["upper_s"]-r["upper_s"])<2e-6
        ok=ok and x["total"]==r["total"]==836829184 and x["excluded"]+x["tested"]==x["total"] and x["separated"]+x["unresolved"]+x["witnesses"]==x["tested"] and x["unresolved"]==0
        ok=ok and x["tested"]+x["seed_checks"]<=100000 and x["node_visits"]<=2000000
        witness=False
        if x["status"]=="CONTACT_BRACKET":
            f=d/f'{x["weather"]}_{x["index"]:02d}.bin'
            witness=independent(load_motion(f)(x["witness_pair"]),x["upper_s"])
        x["independent_witness"]=witness;x["compatible"]=bool(ok and witness);x["hybrid_stats"]=by[key(x)]
    report=dict(status="PASS" if all(x["compatible"] for x in rows) else "FAIL",cases=37,passed=sum(x["compatible"] for x in rows),independent_witnesses=sum(x["independent_witness"] for x in rows),total=sum(x["total"] for x in rows),unresolved=sum(x["unresolved"] for x in rows),elapsed_ms=(time.perf_counter()-t)*1000,rows=rows)
    save("hybrid-native-mesh-result.json",report);assert report["status"]=="PASS"
if mode=="pair":pair()
elif mode=="mesh":mesh()
else:raise ValueError(mode)
