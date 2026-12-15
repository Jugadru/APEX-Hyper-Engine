"""GAL-04: ISPC versus frozen original and strongest native controls."""
from measure import EXE, OUT, SCALES, REPS, require, save, run, rows, summary
import json, os, sys, hashlib
NAMES=("original_aos","scalar_hoisted","avx2","avx512f","ispc_aos_end_to_end","ispc_soa_end_to_end","ispc_aos_prepared","ispc_soa_prepared")
def main():
    cpus=sorted(os.sched_getaffinity(0));require(bool(cpus),"affinity")
    os.sched_setaffinity(0,{cpus[0]})
    root=OUT.parent
    prior=json.loads((root/"report.json").read_text())
    layout=json.loads((root/"layouts"/"report.json").read_text())
    simd=json.loads((root/"simd"/"report.json").read_text())
    require(prior["status"]==layout["status"]==simd["status"]=="PASS","prior gates")
    require(json.loads((root/"environment.json").read_text())["cpu_affinity"]==[cpus[0]],"same CPU")
    expected={x["inventory"]["vehicles"]:x["inventory"] for x in prior["grids"]}
    d=rows(run([EXE,"--directed"],"directed.log"),"GAL_ISPC_DIRECTED")
    require(len(d)==1,"directed inventory");d=d[0]
    active=d["supported"];count=len(active)
    require(active in [[0,1,2,4,5,6,7],list(range(8))],"backend inventory")
    require(d["status"]=="PASS" and d["historical"]==192 and d["tail"]==13 and d["mixed"]==256 and d["comparisons"]==461*(count-1),"directed parity")
    results=[]
    for n in SCALES:
        log=run([EXE,n],f"grid-{n}.log",timeout=600)
        data=rows(log,"GAL_ISPC_SAMPLE");inv=rows(log,"GAL_ISPC_INVENTORY")
        require(len(inv)==1 and len(data)==count*REPS,"sample inventory");inv=inv[0]
        for key in ("vehicles","triangles","components","degenerate","input_hash","output_hash"):
            require(inv[key]==expected[n][key],"reference "+key)
        require([(x["round"],x["arm"]) for x in data]==[(i,active[(i+(count-1-k if i//count%2 else k))%count]) for i in range(REPS) for k in range(count)],"schedule")
        require(all(x["equal"] is True and x["vehicles"]==n and x["ns"]>0 for x in data),"parity")
        arms={}
        for j in active:
            stats=summary([x["ns"] for x in data if x["arm"]==j],inv["triangles"])
            mem=rows(run([EXE,"--memory",n,j],f"mem-{n}-{j}.log"),"GAL_ISPC_MEMORY")
            require(len(mem)==1 and mem[0]["vehicles"]==n and mem[0]["arm"]==j and mem[0]["peak_rss_kib"]>0 and mem[0]["new_calls"]>=n and mem[0]["new_bytes"]>=inv["triangles"]*48,"memory")
            if j>=6:require(mem[0]["prepared_bytes"]>=inv["triangles"]*72 and mem[0]["prep_new_calls"]>=n and mem[0]["prep_ns_single"]>0,"prepared evidence")
            else:require(mem[0]["prepared_bytes"]==0 and mem[0]["prep_new_calls"]==0,"no persistent packing")
            arms[NAMES[j]]=dict(stats=stats,memory=mem[0])
        base=arms[NAMES[0]]
        strongest=min((NAMES[j] for j in active if j<4),key=lambda name:arms[name]["stats"]["p50_ns"])
        native=arms[strongest]
        for arm in arms.values():
            arm["median_speedup"]=base["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["speedup_vs_best_native"]=native["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["p95_ratio"]=arm["stats"]["p95_ns"]/base["stats"]["p95_ns"]
            arm["p99_ratio"]=arm["stats"]["p99_ns"]/base["stats"]["p99_ns"]
            arm["rss_ratio"]=arm["memory"]["peak_rss_kib"]/base["memory"]["peak_rss_kib"]
        row=dict(status="PASS",inventory=inv,arms=arms,best_native=strongest)
        results.append(row);print("GAL_ISPC_GRID "+json.dumps(row),flush=True)
    eligible=[]
    for name in NAMES[4:6]:
        if all(x["arms"][name]["median_speedup"]>=1.10 and x["arms"][name]["speedup_vs_best_native"]>=1.10 and x["arms"][name]["p95_ratio"]<=1.05 and x["arms"][name]["p99_ratio"]<=1.05 and x["arms"][name]["rss_ratio"]<=1.0 for x in results if x["inventory"]["vehicles"]>=24):eligible.append(name)
    report=dict(status="PASS",scope="ISPC AVX2 synthetic binary64 swept AABB; packing and output conversion included end-to-end",directed=d,grids=results,timed_queries=6*count*REPS,eligible=eligible,executable_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest(),original_meshes="NOT_RUN",cross_platform="NOT_RUN",pmu=prior["pmu"])
    save("report.json",report)
    print("GAL_04 "+json.dumps({k:v for k,v in report.items() if k!="grids"}),flush=True)
    return 0
if __name__=="__main__":sys.exit(main())
