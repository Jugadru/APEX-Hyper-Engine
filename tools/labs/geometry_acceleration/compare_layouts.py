"""GAL-02: same-run scalar controls, conversion and prepared layout comparisons."""
from measure import EXE, OUT, SCALES, REPS, require, save, run, rows, summary
import json, os, sys, hashlib
NAMES=("original_aos","aos_accessor","soa_prepared","aosoa_prepared","soa_end_to_end","aosoa_end_to_end")
def main():
    cpus=sorted(os.sched_getaffinity(0));require(bool(cpus),"affinity")
    os.sched_setaffinity(0,{cpus[0]})
    prior=json.loads((OUT.parent/"report.json").read_text())
    require(prior["status"]=="PASS","GAL-01 gate")
    require(json.loads((OUT.parent/"environment.json").read_text())["cpu_affinity"]==[cpus[0]],"same CPU")
    expected={x["inventory"]["vehicles"]:x["inventory"] for x in prior["grids"]}
    d=rows(run([EXE,"--directed"],"directed.log"),"GAL_LAYOUT_DIRECTED")
    require(d==[dict(status="PASS",historical_directed=192,tail_cases=7,candidate_checks=995)],"directed")
    results=[]
    for n in SCALES:
        log=run([EXE,n],f"grid-{n}.log",timeout=600)
        data=rows(log,"GAL_LAYOUT_SAMPLE");c=rows(log,"GAL_LAYOUT_CONVERSION");inv=rows(log,"GAL_LAYOUT_INVENTORY")
        require(len(inv)==1 and len(data)==6*REPS and len(c)==2*REPS,"counts")
        inv=inv[0];ref=expected[n]
        for key in ("vehicles","triangles","components","degenerate","input_hash","output_hash"):
            require(inv[key]==ref[key],f"immutable frozen baseline {key}")
        require([(x["round"],x["arm"]) for x in data]==[(i,(i+(5-k if i//6%2 else k))%6) for i in range(REPS) for k in range(6)],"schedule")
        require([(x["round"],x["layout"]) for x in c]==[(i,(i+k)%2) for i in range(REPS) for k in range(2)],"conversion schedule")
        require(all(x["equal"] is True and x["vehicles"]==n and x["ns"]>0 for x in data),"parity")
        require(all(x["vehicles"]==n and x["ns"]>0 for x in c),"conversion validity")
        arms={}
        for j,name in enumerate(NAMES):
            stats=summary([x["ns"] for x in data if x["arm"]==j],inv["triangles"])
            mem=rows(run([EXE,"--memory",n,j],f"mem-{n}-{j}.log"),"GAL_LAYOUT_MEMORY")
            require(len(mem)==1 and mem[0]["vehicles"]==n and mem[0]["arm"]==j and mem[0]["peak_rss_kib"]>0 and mem[0]["query_new_calls"]>=n and mem[0]["query_new_bytes"]>=inv["triangles"]*48,"memory evidence")
            require(mem[0]["prepared_bytes"]==(inv["soa_bytes"] if j==2 else inv["aosoa_bytes"] if j==3 else 0),"prepared capacity")
            arms[name]=dict(stats=stats,memory=mem[0])
        control=arms[NAMES[0]]["stats"]
        baseline_aa=prior["grids"][SCALES.index(n)]["arms"][0]["p50_ns"]
        # Same-run baseline sanity only; no cross-run winner comparison.
        require(.5<=control["p50_ns"]/baseline_aa<=2,"baseline measurement mismatch")
        for name,arm in arms.items():
            arm["median_speedup"]=control["p50_ns"]/arm["stats"]["p50_ns"]
            arm["p95_ratio"]=arm["stats"]["p95_ns"]/control["p95_ns"]
            arm["p99_ratio"]=arm["stats"]["p99_ns"]/control["p99_ns"]
            arm["rss_ratio"]=arm["memory"]["peak_rss_kib"]/arms[NAMES[0]]["memory"]["peak_rss_kib"]
        conv=[summary([x["ns"] for x in c if x["layout"]==j],inv["triangles"]) for j in range(2)]
        row=dict(inventory=inv,arms=arms,conversion=conv,status="PASS")
        results.append(row);print("GAL_LAYOUT_GRID "+json.dumps(row),flush=True)
    # Gate is for promotion, not for the validity of an experiment that rejects a candidate.
    # Prepared layouts retained as possible SIMD inputs even if no scalar winner.
    eligible=[]
    for name in NAMES[1:]:
        if name.endswith("_prepared"):continue
        if all(x["arms"][name]["median_speedup"]>=1.10 and x["arms"][name]["p95_ratio"]<=1.05 and x["arms"][name]["p99_ratio"]<=1.05 and x["arms"][name]["rss_ratio"]<=1.0 for x in results if x["inventory"]["vehicles"]>=24):
            eligible.append(name)
    report=dict(status="PASS",scope="synthetic scalar layout experiment; no SIMD or runtime integration",directed=d[0],
        grids=results,timed_queries=len(results)*6*REPS,conversion_samples=len(results)*2*REPS,
        eligible_end_to_end=eligible,executable_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest(),
        pmu=prior["pmu"],original_meshes="NOT_RUN")
    save("report.json",report)
    print("GAL_02 "+json.dumps({k:v for k,v in report.items() if k!="grids"}),flush=True)
    return 0
if __name__=="__main__":sys.exit(main())
