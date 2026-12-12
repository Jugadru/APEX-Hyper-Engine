"""GAL-05: dynamic-motion persistent output and allocation comparison."""
from measure import EXE, OUT, SCALES, REPS, require, save, run, rows, summary
import json, os, sys, hashlib
NAMES=("original_aos","scalar_hoisted","avx2","avx512f","fresh_flat_scalar","persistent_nested_scalar","persistent_flat_scalar","persistent_flat_avx2","persistent_flat_avx512f")
CONTROLS={5:1,6:4,7:2,8:3}
def main():
    cpus=sorted(os.sched_getaffinity(0));require(bool(cpus),"affinity")
    os.sched_setaffinity(0,{cpus[0]})
    root=OUT.parent
    prior=json.loads((root/"report.json").read_text())
    for p in ("layouts","simd","ispc"):
        require(json.loads((root/p/"report.json").read_text())["status"]=="PASS","prior gate "+p)
    require(prior["status"]=="PASS" and json.loads((root/"environment.json").read_text())["cpu_affinity"]==[cpus[0]],"same CPU / baseline")
    expected={x["inventory"]["vehicles"]:x["inventory"] for x in prior["grids"]}
    log=run([EXE,"--directed"],"directed.log")
    d=rows(log,"GAL_MEMORY_DIRECTED");life=rows(log,"GAL_MEMORY_LIFECYCLE")
    require(len(d)==len(life)==1,"directed inventory");d=d[0]
    require(life[0]==dict(status="PASS",motion_updates=5,shrink=True,empty=True,regrow=True,invalid_rejections=4,release=True,fixed_shape_allocations=0),"lifecycle")
    active=d["supported"];count=len(active)
    require(active in [[0,1,2,4,5,6,7],list(range(9))],"backend inventory")
    require(d["status"]=="PASS" and d["historical"]==192 and d["tail"]==13 and d["mixed"]==256 and d["comparisons"]==461*(count-1),"directed parity")
    results=[]
    for n in SCALES:
        log=run([EXE,n],f"grid-{n}.log",timeout=600)
        data=rows(log,"GAL_MEMORY_SAMPLE");inv=rows(log,"GAL_MEMORY_INVENTORY")
        require(len(inv)==1 and len(data)==count*REPS,"sample inventory");inv=inv[0]
        for key in ("vehicles","triangles","components","degenerate","input_hash","output_hash"):
            require(inv[key]==expected[n][key],"reference "+key)
        require(inv["changed_rounds"]==REPS,"dynamic motion")
        require([(x["round"],x["arm"]) for x in data]==[(i,active[(i+(count-1-k if i//count%2 else k))%count]) for i in range(REPS) for k in range(count)],"schedule")
        require(all(x["equal"] is True and x["vehicles"]==n and x["ns"]>0 for x in data),"sample")
        arms={}
        for j in active:
            stats=summary([x["ns"] for x in data if x["arm"]==j],inv["triangles"])
            mem=rows(run([EXE,"--memory",n,j],f"mem-{n}-{j}.log"),"GAL_MEMORY_RESOURCE")
            require(len(mem)==1,"resource row");m=mem[0]
            require(m["vehicles"]==n and m["arm"]==j and m["peak_rss_kib"]>0 and m["first_new_calls"]>0 and m["first_new_bytes"]>=inv["triangles"]*48,"first allocation")
            if j>=5:
                require(m["retained_bytes"]>=inv["triangles"]*48 and m["steady_new_calls"]==m["steady_new_bytes"]==0,"persistent zero allocation")
            else:
                require(m["retained_bytes"]==0 and m["steady_new_calls"]>0 and m["steady_new_bytes"]>=inv["triangles"]*48,"fresh allocation")
            arms[NAMES[j]]=dict(stats=stats,memory=m)
        base=arms[NAMES[0]]
        for j in active:
            arm=arms[NAMES[j]]
            control=arms[NAMES[CONTROLS.get(j,0)]]
            arm["median_speedup"]=base["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["speedup_vs_matching_control"]=control["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["p95_ratio"]=arm["stats"]["p95_ns"]/base["stats"]["p95_ns"]
            arm["p99_ratio"]=arm["stats"]["p99_ns"]/base["stats"]["p99_ns"]
            arm["rss_ratio"]=arm["memory"]["peak_rss_kib"]/base["memory"]["peak_rss_kib"]
        row=dict(status="PASS",inventory=inv,arms=arms)
        results.append(row);print("GAL_MEMORY_GRID "+json.dumps(row),flush=True)
    eligible=[]
    for j in active:
        if j<5:continue
        name=NAMES[j]
        if all(x["arms"][name]["median_speedup"]>=1.10 and x["arms"][name]["speedup_vs_matching_control"]>=1.10 and x["arms"][name]["p95_ratio"]<=1.05 and x["arms"][name]["p99_ratio"]<=1.05 and x["arms"][name]["rss_ratio"]<=1.0 for x in results if x["inventory"]["vehicles"]>=24):eligible.append(name)
    report=dict(status="PASS",scope="persistent output buffers and contiguous arena; dynamic synthetic swept AABB only",directed=d,lifecycle=life[0],grids=results,timed_queries=6*count*REPS,eligible=eligible,executable_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest(),original_meshes="NOT_RUN",pmu=prior["pmu"],mimalloc="NOT_RUN")
    save("report.json",report)
    print("GAL_05 "+json.dumps({k:v for k,v in report.items() if k!="grids"}),flush=True)
    return 0
if __name__=="__main__":sys.exit(main())
