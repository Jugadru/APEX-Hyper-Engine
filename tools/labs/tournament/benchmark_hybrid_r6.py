"""R6: SIMD plus process-isolated parallel historical replay.
Every shard uses the SAME original first-case topology by prepending the
first case, then discarding its redundant output only after checking parity.
Wall time includes all duplicate work and process startup. No live tick claim.
"""
import json, os, subprocess, sys, time, statistics, concurrent.futures, resource
from pathlib import Path
p=Path(sys.argv[1]);exe=sys.argv[2]
d=Path(os.environ["APEX_TEMPORAL_EXPORT_DIR"]);files=sorted(d.glob("*.bin"))
assert len(files)==37
r5=json.loads((p/"hybrid-r5-result.json").read_text())
assert r5["status"]=="PASS" and r5["winner"]=="fast"
key=lambda x:(x["weather"],x["index"])
prefixes=("APEX_NATIVE_TEMPORAL_CASE","APEX_HYBRID_MESH_STATS","APEX_HYBRID_FILTER")
def stable(x):return {k:v for k,v in x.items() if k not in ("build_us","query_us","fast_ns","exact_ns")}
def parse(txt):
    allrows=[]
    for prefix in prefixes:
        rows=[json.loads(l.split(" ",1)[1]) for l in txt.splitlines() if l.startswith(prefix+" ")]
        assert len(rows)==len({key(x) for x in rows})
        allrows.append({key(x):x for x in rows})
    assert set(allrows[0])==set(allrows[1])==set(allrows[2])
    return {k:tuple(stable(x[k]) for x in allrows) for k in allrows[0]},sum(x["query_us"] for x in allrows[0].values())
ref,_=parse((p/"hybrid-r5-1-fast.log").read_text())
assert len(ref)==37
env={**os.environ,"APEX_HYBRID_HINT":"bucket","APEX_HYBRID_FILTER":"fast"}
available=[]
for mode in ("scalar","sse2","avx2","auto"):
    q=subprocess.run([exe,"--capability"],env={**env,"APEX_HYBRID_SIMD":mode},capture_output=True,text=True,timeout=20)
    if q.returncode==77:
        print("APEX_R6_UNSUPPORTED "+mode,flush=True);continue
    q.check_returncode()
    actual=json.loads(q.stdout.split("APEX_HYBRID_SIMD ",1)[1].splitlines()[0])["actual"]
    if mode!="auto":available.append(mode)
assert "scalar" in available
cpus=len(os.sched_getaffinity(0)) if hasattr(os,"sched_getaffinity") else (os.cpu_count() or 1)
workers=min(4,cpus)
def trial(mode,n,i):
    # Each process receives a balanced strided shard, preserving first topology.
    shards=[files[j::n] for j in range(n)]
    args=[x if x[0]==files[0] else [files[0],*x] for x in shards]
    def task(j):
        log=p/f"hybrid-r6-{i}-{mode}-{n}-shard{j}.log"
        with log.open("w") as f:
            q=subprocess.run([exe,*map(str,args[j])],env={**env,"APEX_HYBRID_SIMD":mode},stdout=f,stderr=subprocess.STDOUT,timeout=600)
        q.check_returncode();txt=log.read_text()
        rows,query=parse(txt)
        actual=json.loads(txt.split("APEX_HYBRID_SIMD ",1)[1].splitlines()[0])["actual"]
        assert actual==mode
        return rows,query
    t=time.perf_counter()
    with concurrent.futures.ThreadPoolExecutor(max_workers=n) as pool:
        results=list(pool.map(task,range(n)))
    wall=(time.perf_counter()-t)*1000
    combined={};checked=0;bad=[];duplicate=0;query=0
    for rows,us in results:
        query+=us
        for k,x in rows.items():
            checked+=1
            if k in combined:duplicate+=1
            if x!=ref.get(k):bad.append(dict(key=k,actual=x,expected=ref.get(k)))
            combined[k]=x
    ok=len(combined)==37 and set(combined)==set(ref) and not bad and checked==37+n-1 and duplicate==n-1
    if bad:(p/f"hybrid-r6-{i}-mismatch.json").write_text(json.dumps(bad,indent=2))
    out=dict(mode=mode,workers=n,trial=i,status="PASS" if ok else "FAIL",unique=len(combined),checked=checked,duplicate=duplicate,query_sum_us=query,wall_ms=wall,child_maxrss_kib=resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss)
    print("APEX_HYBRID_R6_TRIAL "+json.dumps(out),flush=True)
    return out
configs=[(m,1) for m in available]
if workers>=2:
    configs+=[("scalar",2)]
    if workers>2:configs+=[("scalar",workers)]
    if "avx2" in available:configs+=[("avx2",workers)]
    elif "sse2" in available:configs+=[("sse2",workers)]
configs=list(dict.fromkeys(configs))
trials=[trial(m,n,i) for i,(m,n) in enumerate(configs+list(reversed(configs)))]
methods=[]
for m,n in configs:
    rows=[x for x in trials if x["mode"]==m and x["workers"]==n]
    methods.append(dict(mode=m,workers=n,status="PASS" if all(x["status"]=="PASS" for x in rows) else "FAIL",median_wall_ms=statistics.median(x["wall_ms"] for x in rows),median_query_sum_us=statistics.median(x["query_sum_us"] for x in rows)))
baseline=methods[0]["median_wall_ms"]
for x in methods:x["speedup"]=baseline/x["median_wall_ms"]
eligible=[x for x in methods if x["status"]=="PASS" and x["speedup"]>=1.10]
winner=max(eligible,key=lambda x:x["speedup"]) if eligible else methods[0]
ok=all(x["status"]=="PASS" for x in methods)
report=dict(status="PASS" if ok else "FAIL",scope="independent snapshot replay throughput, not within-tick latency",cpu_affinity=cpus,available=available,methods=methods,winner=winner,trials=trials)
(p/"hybrid-r6-result.json").write_text(json.dumps(report,indent=2)+"\n")
print("APEX_HYBRID_R6 "+json.dumps(report),flush=True)
assert ok,"R6 SIMD/parallel parity failure"
