"""GAL-08: compare static/dynamic scheduling, native and pinned library controls."""
from measure import EXE, OUT, SCALES, REPS, require, save, run, rows, summary
import hashlib,json,os,sys
NAMES=("original","serial_avx2","gal07_pool2","gal07_pool4","static_2048","dynamic_vehicle","dynamic_2048","dynamic_256","taskflow_static","taskflow_guided","tbb_static","tbb_auto")
def main():
    cpus=sorted(os.sched_getaffinity(0))[:4]
    require(len(cpus)>=2,"two logical CPUs")
    os.sched_setaffinity(0,set(cpus));root=OUT.parent
    prior=json.loads((root/"report.json").read_text())
    for p in ("layouts","simd","ispc","memory","cache","threads"):
        require(json.loads((root/p/"report.json").read_text())["status"]=="PASS","prior gate "+p)
    require(prior["status"]=="PASS" and json.loads((root/"environment.json").read_text())["cpu_affinity"]==[cpus[0]],"baseline CPU")
    expected={x["inventory"]["vehicles"]:x["inventory"] for x in prior["grids"]}
    d=rows(run([EXE,"--directed"],"directed.log"),"GAL_SCHED_DIRECTED")
    active=[j for j in range(12) if j!=3 or len(cpus)>=4];count=len(active)
    native=[j for j in active if j<8]
    require(d==[dict(status="PASS",historical=192,tail=13,mixed=256,partition_epochs=32,comparisons=493*(count-1),workers=4 if len(cpus)>=4 else 2,supported=active)],"directed parity")
    tsan=json.loads((root/"scheduler-tsan.json").read_text())
    require(tsan==dict(status="PASS",scope="native directed scheduler only",supported=native),"native sanitizer")
    results=[]
    for profile in (0,1):
      for n in SCALES:
        log=run([EXE,n,profile],f"grid-{profile}-{n}.log",timeout=600)
        data=rows(log,"GAL_SCHED_SAMPLE");inv=rows(log,"GAL_SCHED_INVENTORY");sync=rows(log,"GAL_SCHED_SYNC")
        require(len(inv)==1 and len(data)==count*REPS,"sample inventory");inv=inv[0]
        for key in ("vehicles","triangles","components","degenerate","input_hash","output_hash"):
            require(inv[key]==expected[n][key],"reference "+key)
        require(inv["profile"]==profile and inv["changed_rounds"]==REPS,"dynamic motion")
        require([(x["round"],x["arm"]) for x in data]==[(i,active[(i+(count-1-k if i//count%2 else k))%count]) for i in range(REPS) for k in range(count)],"schedule")
        require(all(x["equal"] is True and x["vehicles"]==n and x["profile"]==profile and x["ns"]>0 for x in data),"parity")
        require([(x["arm"],x["round"]) for x in sync]==[(j,i) for j in active if j>=4 for i in range(REPS)],"sync inventory")
        require(all(x["vehicles"]==n and x["profile"]==profile and x["ns"]>0 for x in sync),"sync validity")
        arms={}
        for j in active:
            stats=summary([x["ns"] for x in data if x["arm"]==j],inv["triangles"])
            mem=rows(run([EXE,"--memory",n,profile,j],f"mem-{profile}-{n}-{j}.log"),"GAL_SCHED_RESOURCE")
            require(len(mem)==1,"resource row");m=mem[0]
            require(m["vehicles"]==n and m["profile"]==profile and m["arm"]==j and m["peak_rss_kib"]>0 and m["first_new_calls"]>0 and m["first_new_bytes"]>=inv["triangles"]*48,"resource")
            if j==0:require(m["retained_bytes"]==0 and m["steady_new_calls"]>0,"fresh allocation")
            else:
                require(m["retained_bytes"]>=inv["triangles"]*48,"persistent capacity")
                if j<8:require(m["steady_new_calls"]==m["steady_new_bytes"]==0,"native steady allocation")
            require(m["allocation_scope"]==("caller_only" if j>=8 else "caller_and_native_workers"),"allocation scope")
            arms[NAMES[j]]=dict(stats=stats,memory=m)
            if j>=4:arms[NAMES[j]]["empty_dispatch"]=summary([x["ns"] for x in sync if x["arm"]==j],1)
        base=arms[NAMES[0]];control=arms[NAMES[3 if 3 in active else 2]]
        for j in active:
            arm=arms[NAMES[j]]
            arm["median_speedup"]=base["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["speedup_vs_gal07"]=control["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["p95_ratio"]=arm["stats"]["p95_ns"]/base["stats"]["p95_ns"]
            arm["p99_ratio"]=arm["stats"]["p99_ns"]/base["stats"]["p99_ns"]
            arm["rss_ratio"]=arm["memory"]["peak_rss_kib"]/base["memory"]["peak_rss_kib"]
        row=dict(status="PASS",inventory=inv,arms=arms)
        results.append(row);print("GAL_SCHED_GRID "+json.dumps(row),flush=True)
    eligible=[]
    for j in range(4,8):
        name=NAMES[j]
        if all(x["arms"][name]["median_speedup"]>=1.10 and x["arms"][name]["speedup_vs_gal07"]>=1.10 and x["arms"][name]["p95_ratio"]<=1.05 and x["arms"][name]["p99_ratio"]<=1.05 and x["arms"][name]["rss_ratio"]<=1.0 for x in results if x["inventory"]["vehicles"]>=24):eligible.append(name)
    report=dict(status="PASS",scope="native and external task scheduling; two full synthetic swept AABB motion profiles",directed=d[0],grids=results,tsan=tsan,external_tsan="NOT_RUN",external_allocation_coverage="caller_only",external_promotion="BLOCKED",logical_cpus=cpus,timed_queries=12*count*REPS,sync_samples=12*8*REPS,eligible=eligible,executable_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest(),original_meshes="NOT_RUN",pmu=prior["pmu"])
    save("report.json",report)
    print("GAL_08 "+json.dumps({k:v for k,v in report.items() if k!="grids"}),flush=True)
    return 0
if __name__=="__main__":sys.exit(main())
