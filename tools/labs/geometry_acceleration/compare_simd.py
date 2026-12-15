"""GAL-03 native SIMD, exact parity, same-run comparison; unsupported ISAs explicitly NOT_RUN."""
from measure import EXE, OUT, SCALES, REPS, require, save, run, rows, summary
import hashlib,json,os,sys
NAMES=("original_aos","scalar_hoisted","sse2","avx2","avx512f","auto")
def main():
    cpus=sorted(os.sched_getaffinity(0));require(bool(cpus),"affinity")
    os.sched_setaffinity(0,{cpus[0]})
    prior=json.loads((OUT.parent/"report.json").read_text())
    layout=json.loads((OUT.parent/"layouts"/"report.json").read_text())
    require(prior["status"]==layout["status"]=="PASS","prior gates")
    require(json.loads((OUT.parent/"environment.json").read_text())["cpu_affinity"]==[cpus[0]],"same CPU")
    expected={x["inventory"]["vehicles"]:x["inventory"] for x in prior["grids"]}
    directed=rows(run([EXE,"--directed"],"directed.log"),"GAL_SIMD_DIRECTED")
    require(len(directed)==1,"directed row")
    d=directed[0];active=d["supported"];count=len(active)
    require(active==sorted(set(active)) and set((0,1,5))<=set(active)<=set(range(6)),"backend inventory")
    require(d["status"]=="PASS" and d["historical"]==192 and d["tail"]==13 and d["mixed"]==256 and d["comparisons"]==461*count,"directed parity")
    require(d["auto_backend"]==max(j for j in active if j<5),"auto backend")
    # Native x86 CI must actually exercise both SSE2 and AVX2; AVX512 is optional.
    require({2,3}<=set(active),"required SIMD runner capabilities")
    results=[]
    for n in SCALES:
        log=run([EXE,n],f"grid-{n}.log",timeout=600)
        data=rows(log,"GAL_SIMD_SAMPLE");inv=rows(log,"GAL_SIMD_INVENTORY")
        require(len(inv)==1 and len(data)==count*REPS,"inventory")
        inv=inv[0]
        for key in ("vehicles","triangles","components","degenerate","input_hash","output_hash"):
            require(inv[key]==expected[n][key],"reference "+key)
        require([(x["round"],x["arm"]) for x in data]==[(i,active[(i+(count-1-k if i//count%2 else k))%count]) for i in range(REPS) for k in range(count)],"schedule")
        require(all(x["equal"] is True and x["vehicles"]==n and x["ns"]>0 for x in data),"sample")
        arms={}
        for j in active:
            stats=summary([x["ns"] for x in data if x["arm"]==j],inv["triangles"])
            mem=rows(run([EXE,"--memory",n,j],f"mem-{n}-{j}.log"),"GAL_SIMD_MEMORY")
            require(len(mem)==1 and mem[0]["vehicles"]==n and mem[0]["arm"]==j and mem[0]["peak_rss_kib"]>0 and mem[0]["new_calls"]>=n and mem[0]["new_bytes"]>=inv["triangles"]*48,"memory")
            arms[NAMES[j]]=dict(stats=stats,memory=mem[0])
        control=arms[NAMES[0]]
        scalar=arms[NAMES[1]]
        for arm in arms.values():
            arm["median_speedup"]=control["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["speedup_vs_hoisted"]=scalar["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["p95_ratio"]=arm["stats"]["p95_ns"]/control["stats"]["p95_ns"]
            arm["p99_ratio"]=arm["stats"]["p99_ns"]/control["stats"]["p99_ns"]
            arm["rss_ratio"]=arm["memory"]["peak_rss_kib"]/control["memory"]["peak_rss_kib"]
        row=dict(status="PASS",inventory=inv,arms=arms)
        results.append(row);print("GAL_SIMD_GRID "+json.dumps(row),flush=True)
    eligible=[]
    for j in active[1:]:
        name=NAMES[j]
        if all(x["arms"][name]["median_speedup"]>=1.10 and x["arms"][name]["p95_ratio"]<=1.05 and x["arms"][name]["p99_ratio"]<=1.05 and x["arms"][name]["rss_ratio"]<=1.0 for x in results if x["inventory"]["vehicles"]>=24):
            eligible.append(name)
    report=dict(status="PASS",scope="native binary64 SIMD with scalar fallback; synthetic swept AABB only",directed=d,
        grids=results,timed_queries=6*count*REPS,eligible=eligible,unsupported={NAMES[j]:"NOT_RUN" for j in range(6) if j not in active},
        executable_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest(),pmu=prior["pmu"],
        highway="NOT_RUN",arm_neon="NOT_RUN",original_meshes="NOT_RUN")
    save("report.json",report)
    print("GAL_03 "+json.dumps({k:v for k,v in report.items() if k!="grids"}),flush=True)
    return 0
if __name__=="__main__":sys.exit(main())
