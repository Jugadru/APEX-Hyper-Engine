"""GAL-07: deterministic static partitions, same-run serial and threaded controls."""
from measure import EXE, OUT, SCALES, REPS, require, save, run, rows, summary
import hashlib,json,os,sys
from pathlib import Path
NAMES=("original_aos","scalar_hoisted","fresh_avx2","persistent_avx2","pool1","pool2","pool4")
def main():
    cpus=sorted(os.sched_getaffinity(0))[:4]
    require(len(cpus)>=2,"two logical CPUs")
    os.sched_setaffinity(0,set(cpus))
    root=OUT.parent
    prior=json.loads((root/"report.json").read_text())
    for p in ("layouts","simd","ispc","memory","cache"):
        require(json.loads((root/p/"report.json").read_text())["status"]=="PASS","prior gate "+p)
    require(prior["status"]=="PASS" and json.loads((root/"environment.json").read_text())["cpu_affinity"]==[cpus[0]],"baseline CPU")
    topo={}
    for cpu in cpus:
        base=Path(f"/sys/devices/system/cpu/cpu{cpu}/topology")
        topo[cpu]={k:(base/k).read_text().strip() for k in ("core_id","physical_package_id","thread_siblings_list") if (base/k).exists()}
    save("affinity.json",dict(logical_cpus=cpus,topology=topo))
    expected={x["inventory"]["vehicles"]:x["inventory"] for x in prior["grids"]}
    d=rows(run([EXE,"--directed"],"directed.log"),"GAL_THREADS_DIRECTED")
    require(len(d)==1,"directed inventory");d=d[0]
    active=list(range(7 if len(cpus)==4 else 6));count=len(active)
    require(d==dict(status="PASS",historical=192,tail=13,mixed=256,partition_epochs=32,comparisons=461*(count-1),cpus=cpus,supported=active),"directed parity")
    results=[]
    for n in SCALES:
        log=run([EXE,n],f"grid-{n}.log",timeout=600)
        data=rows(log,"GAL_THREADS_SAMPLE");inv=rows(log,"GAL_THREADS_INVENTORY");sync=rows(log,"GAL_THREADS_SYNC")
        require(len(inv)==1 and len(data)==count*REPS,"sample inventory");inv=inv[0]
        for key in ("vehicles","triangles","components","degenerate","input_hash","output_hash"):
            require(inv[key]==expected[n][key],"reference "+key)
        require(inv["changed_rounds"]==REPS,"dynamic motion")
        require([(x["round"],x["arm"]) for x in data]==[(i,active[(i+(count-1-k if i//count%2 else k))%count]) for i in range(REPS) for k in range(count)],"schedule")
        require(all(x["equal"] is True and x["vehicles"]==n and x["ns"]>0 for x in data),"parity")
        require([(x["arm"],x["round"]) for x in sync]==[(j,i) for j in active if j>=4 for i in range(REPS)],"sync inventory")
        require(all(x["vehicles"]==n and x["ns"]>0 for x in sync),"sync validity")
        arms={}
        for j in active:
            stats=summary([x["ns"] for x in data if x["arm"]==j],inv["triangles"])
            mem=rows(run([EXE,"--memory",n,j],f"mem-{n}-{j}.log"),"GAL_THREADS_RESOURCE")
            require(len(mem)==1,"resource row");m=mem[0]
            require(m["vehicles"]==n and m["arm"]==j and m["peak_rss_kib"]>0 and m["first_new_calls"]>0 and m["first_new_bytes"]>=inv["triangles"]*48,"first allocation")
            if j>=3:require(m["retained_bytes"]>=inv["triangles"]*48 and m["steady_new_calls"]==m["steady_new_bytes"]==0,"persistent allocations")
            else:require(m["retained_bytes"]==0 and m["steady_new_calls"]>0,"fresh allocation")
            require((m["pool_startup_ns_single"]>0)==(j>=4),"startup timing")
            arms[NAMES[j]]=dict(stats=stats,memory=m)
            if j>=4:arms[NAMES[j]]["empty_dispatch"]=summary([x["ns"] for x in sync if x["arm"]==j],1)
        base=arms[NAMES[0]];serial=arms[NAMES[3]]
        for j in active:
            arm=arms[NAMES[j]]
            arm["median_speedup"]=base["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["speedup_vs_serial"]=serial["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["p95_ratio"]=arm["stats"]["p95_ns"]/base["stats"]["p95_ns"]
            arm["p99_ratio"]=arm["stats"]["p99_ns"]/base["stats"]["p99_ns"]
            arm["rss_ratio"]=arm["memory"]["peak_rss_kib"]/base["memory"]["peak_rss_kib"]
            if j>=4:arm["logical_worker_efficiency"]=arm["speedup_vs_serial"]/{4:1,5:2,6:4}[j]
        row=dict(status="PASS",inventory=inv,arms=arms)
        results.append(row);print("GAL_THREADS_GRID "+json.dumps(row),flush=True)
    # Correctness of experiment separate from promotion. TSan is a mandatory stage gate.
    tsan=json.loads((root/"tsan.json").read_text())
    require(tsan["status"]=="PASS","ThreadSanitizer gate")
    eligible=[]
    for j in active:
        if j<5:continue
        name=NAMES[j]
        if all(x["arms"][name]["median_speedup"]>=1.10 and x["arms"][name]["speedup_vs_serial"]>=1.10 and x["arms"][name]["p95_ratio"]<=1.05 and x["arms"][name]["p99_ratio"]<=1.05 and x["arms"][name]["rss_ratio"]<=1.0 for x in results if x["inventory"]["vehicles"]>=24):eligible.append(name)
    report=dict(status="PASS",scope="static vehicle partitions and persistent worker threads; synthetic swept AABB",directed=d,grids=results,tsan=tsan,logical_cpus=cpus,timed_queries=6*count*REPS,sync_samples=6*(count-4)*REPS,eligible=eligible,unsupported={} if count==7 else {"pool4":"NOT_RUN"},executable_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest(),original_meshes="NOT_RUN",pmu=prior["pmu"])
    save("report.json",report)
    print("GAL_07 "+json.dumps({k:v for k,v in report.items() if k!="grids"}),flush=True)
    return 0
if __name__=="__main__":sys.exit(main())
