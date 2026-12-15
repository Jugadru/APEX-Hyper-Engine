"""GAL-09: real phase and per-job profiling, paired on/off overhead, trace verification."""
from measure import EXE, OUT, SCALES, REPS, require, save, run, rows, summary
import csv, hashlib, json, os, sys, statistics
from pathlib import Path
NAMES={4:"static_2048",5:"dynamic_vehicle",6:"dynamic_2048"}
def main():
    cpus=sorted(os.sched_getaffinity(0))[:4];require(len(cpus)>=2,"CPU set")
    os.sched_setaffinity(0,set(cpus));root=OUT.parent
    prior=json.loads((root/"report.json").read_text())
    for p in ("layouts","simd","ispc","memory","cache","threads","scheduler"):
        require(json.loads((root/p/"report.json").read_text())["status"]=="PASS","prior gate "+p)
    require(prior["status"]=="PASS" and json.loads((root/"environment.json").read_text())["cpu_affinity"]==[cpus[0]],"CPU")
    expected={x["inventory"]["vehicles"]:x["inventory"] for x in prior["grids"]}
    workers=4 if len(cpus)>=4 else 2
    results=[]
    for profile in (0,1):
      for n in SCALES:
        log=run([EXE,n,profile],f"grid-{profile}-{n}.log",timeout=600)
        data=rows(log,"GAL_PROFILE_SAMPLE");inv=rows(log,"GAL_PROFILE_INVENTORY")
        require(len(inv)==1 and len(data)==6*REPS,"sample inventory");inv=inv[0]
        for key in ("vehicles","triangles","components","degenerate","input_hash","output_hash"):
            require(inv[key]==expected[n][key],"reference "+key)
        require(inv["profile"]==profile and inv["rounds"]==REPS and inv["workers"]==workers and inv["process_peak_rss_kib"]>0,"inventory")
        schedule=[(i,4+j//2,bool(j%2)) for i in range(REPS) for k in range(6) for j in [(i+(5-k if i//6%2 else k))%6]]
        require([(x["round"],x["arm"],x["instrumented"]) for x in data]==schedule,"schedule")
        for x in data:
            require(x["equal"] is True and x["vehicles"]==n and x["profile"]==profile and 0<x["dispatch_ns"]<=x["ns"] and 0<x["build_ns"]<=x["ns"],"phase parity")
            if x["instrumented"]:
                jobs=n if x["arm"]==5 else n*((28928+2047)//2048)
                require(x["jobs"]==jobs and x["triangles"]==inv["triangles"] and x["migrations"]==0,"job inventory")
                for key in ("per_cpu_ns","per_wall_ns","per_jobs","per_triangles"):
                    require(len(x[key])==workers and all(v>=0 for v in x[key]),"worker metric")
                require(sum(x["per_jobs"])==jobs and sum(x["per_triangles"])==inv["triangles"] and sum(x["per_cpu_ns"])==x["worker_cpu_ns"] and sum(x["per_wall_ns"])==x["worker_wall_ns"],"worker sums")
                require(0<x["worker_cpu_ns"] and 0<x["max_job_wall_ns"]<=x["worker_wall_ns"],"worker time")
        arms={}
        for arm,name in NAMES.items():
            off=[x for x in data if x["arm"]==arm and not x["instrumented"]]
            on=[x for x in data if x["arm"]==arm and x["instrumented"]]
            s0=summary([x["ns"] for x in off],inv["triangles"])
            s1=summary([x["ns"] for x in on],inv["triangles"])
            ratio=s1["p50_ns"]/s0["p50_ns"]
            # Work sum can exceed elapsed time due to concurrent jobs. Not an additive wall breakdown.
            arms[name]=dict(off=s0,on=s1,overhead_ratio=ratio,overhead_p99_ratio=s1["p99_ns"]/s0["p99_ns"],
                paired_median_ratio=statistics.median(b["ns"]/a["ns"] for a,b in zip(off,on)),
                build_p50_ns=statistics.median(x["build_ns"] for x in off),
                dispatch_p50_ns=statistics.median(x["dispatch_ns"] for x in off),
                worker_cpu_sum_p50_ns=statistics.median(x["worker_cpu_ns"] for x in on),
                worker_wall_sum_p50_ns=statistics.median(x["worker_wall_ns"] for x in on),
                max_job_wall_p50_ns=statistics.median(x["max_job_wall_ns"] for x in on),
                worker_cpu_balance_p50=statistics.median(sum(x["per_cpu_ns"])/(workers*max(x["per_cpu_ns"])) for x in on),
                occupied_worker_cpu_p50=statistics.median(x["worker_cpu_ns"]/(workers*x["dispatch_ns"]) for x in on),
                profile_overhead_acceptable=ratio<=1.10)
        row=dict(status="PASS",inventory=inv,arms=arms)
        results.append(row);print("GAL_PROFILE_GRID "+json.dumps(row),flush=True)
    trace=Path(root/"trace.tracy")
    require(trace.is_file() and trace.stat().st_size>0,"Tracy trace")
    raw=(root/"tracy-client.log").read_text()
    require("GAL_TRACY_CAPTURE PASS" in raw,"Tracy client exit")
    traced=rows(raw,"GAL_PROFILE_SAMPLE")
    require(len(traced)==48 and all(x["equal"] and x["instrumented"] for x in traced),"capture parity")
    with (root/"tracy-zones.csv").open() as f:
        table=list(csv.DictReader(f))
    counts={}
    for x in table:
        if x["name"].startswith("GAL "):
            counts[x["name"]]=counts.get(x["name"],0)+int(x["counts"])
    expected_jobs=sum(x["jobs"] for x in traced)
    require(counts.get("GAL query",0)>=48 and counts.get("GAL build descriptors",0)>=48 and counts.get("GAL dispatch and barrier",0)>=48 and counts.get("GAL job",0)>=expected_jobs,"Tracy zone accounting")
    tracy=dict(status="PASS",capture_queries=len(traced),minimum_job_zones=expected_jobs,zone_counts=counts,trace_bytes=trace.stat().st_size,trace_sha256=hashlib.sha256(trace.read_bytes()).hexdigest())
    report=dict(status="PASS",scope="native task profiling, two synthetic motion profiles, full six-scale paired timing; Tracy capture separate diagnostic",grids=results,tracy=tracy,timed_queries=12*6*REPS,profiled_queries=12*3*REPS,executable_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest(),pmu=prior["pmu"],original_meshes="NOT_RUN",external_worker_profiling="NOT_RUN")
    save("report.json",report)
    print("GAL_09 "+json.dumps({k:v for k,v in report.items() if k!="grids"}),flush=True)
    return 0
if __name__=="__main__":sys.exit(main())
