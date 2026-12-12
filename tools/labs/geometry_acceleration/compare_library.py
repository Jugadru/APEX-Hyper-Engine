"""GAL-13: public API full workload parity, overhead and resource measurements."""
from measure import EXE, OUT, SCALES, REPS, require, save, run, rows, summary
import hashlib,json,os,sys
GRID=(*SCALES,96,128)
NAMES=("original","direct_serial_avx2","direct_parallel_avx2","library_scalar","library_avx2","library_auto_parallel")
def main():
    cpus=sorted(os.sched_getaffinity(0))[:4];require(len(cpus)>=2,"CPU set")
    os.sched_setaffinity(0,set(cpus));root=OUT.parent
    prior=json.loads((root/"report.json").read_text())
    for p in ("layouts","simd","ispc","memory","cache","threads","scheduler","profile","spatial","vulkan","large-grid"):
        require(json.loads((root/p/"report.json").read_text())["status"]=="PASS","prior gate "+p)
    require(prior["status"]=="PASS" and json.loads((root/"environment.json").read_text())["cpu_affinity"]==[cpus[0]],"baseline CPU")
    grid=json.loads((root/"large-grid"/"report.json").read_text())
    expected={(x["inventory"]["vehicles"],x["inventory"]["profile"]):x["inventory"] for x in grid["grids"]}
    require((root/"library-consumer.log").read_text().strip()=="GAL_LIBRARY_CONSUMER PASS","installed consumer")
    san=json.loads((root/"library-sanitizers.json").read_text())
    require(san==dict(status="PASS",tsan="PASS",asan_ubsan="PASS"),"sanitizers")
    d=rows(run([EXE,"--directed"],"directed.log",300),"GAL_LIBRARY_DIRECTED")
    require(d==[dict(status="PASS",comparisons=497*3,invalid_rejections=11,independent_sessions=2,extended_shapes=4)],"directed parity")
    results=[]
    for profile in (0,1):
      for n in GRID:
        data_log=run([EXE,n,profile],f"grid-{profile}-{n}.log",timeout=1200)
        data=rows(data_log,"GAL_LIBRARY_SAMPLE");inv=rows(data_log,"GAL_LIBRARY_INVENTORY")
        require(len(inv)==1 and len(data)==6*REPS,"inventory");inv=inv[0]
        for key in ("vehicles","profile","triangles","input_hash","output_hash"):require(inv[key]==expected[n,profile][key],"reference "+key)
        require(inv["workers"]==(4 if len(cpus)>=4 else 2),"workers")
        require([(x["round"],x["arm"]) for x in data]==[(i,(i+(5-k if i//6%2 else k))%6) for i in range(REPS) for k in range(6)],"schedule")
        for i in range(REPS):
            require(len({(x["hit_hash"],x["hits"]) for x in data[i*6:i*6+6]})==1,"parity")
        require(all(x["equal"] is True and x["vehicles"]==n and x["profile"]==profile and x["ns"]>0 and x["checks"]==n*28928*6 and 0<=x["hits"]<=x["checks"] for x in data),"full workload")
        arms={}
        for j,name in enumerate(NAMES):
            selected=[x for x in data if x["arm"]==j]
            mem=rows(run([EXE,"--memory",n,profile,j],f"mem-{profile}-{n}-{j}.log",300),"GAL_LIBRARY_RESOURCE")
            require(len(mem)==1,"resource");m=mem[0]
            require(m["vehicles"]==n and m["profile"]==profile and m["arm"]==j and m["rss_kib"]>0 and m["retained_bytes"]>0 and m["setup_ns"]>0,"resource inventory")
            if j:
                require(m["retained_bytes"]>=n*28928*72 and m["first_new_calls"]==m["first_new_bytes"]==m["steady_new_calls"]==m["steady_new_bytes"]==0,"caller steady allocation")
            else:require(m["steady_new_calls"]>0,"original allocation")
            arms[name]=dict(stats=summary([x["ns"] for x in selected],inv["triangles"]),memory=m)
        base=arms["original"]
        for j,name in enumerate(NAMES):
            x=arms[name];control=arms["direct_parallel_avx2" if j==5 else "direct_serial_avx2"]
            x["speedup_vs_original"]=base["stats"]["p50_ns"]/x["stats"]["p50_ns"]
            x["ratio_vs_direct"]=x["stats"]["p50_ns"]/control["stats"]["p50_ns"]
            x["p95_ratio"]=x["stats"]["p95_ns"]/base["stats"]["p95_ns"]
            x["p99_ratio"]=x["stats"]["p99_ns"]/base["stats"]["p99_ns"]
            x["rss_ratio"]=x["memory"]["rss_kib"]/base["memory"]["rss_kib"]
        row=dict(status="PASS",inventory=inv,arms=arms)
        results.append(row);print("GAL_LIBRARY_GRID "+json.dumps(row),flush=True)
    report=dict(status="PASS",scope="experimental installed C++17 API; synthetic sweep and exact region lookup",directed=d[0],sanitizers=san,consumer="PASS",grids=results,timed_queries=16*6*REPS,allocation_coverage="caller ordinary new; library workers not instrumented",promotion="BLOCKED",original_meshes="NOT_RUN",physical_gpu="NOT_RUN",cross_platform="NOT_RUN",executable_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest())
    save("report.json",report)
    print("GAL_13 "+json.dumps({k:v for k,v in report.items() if k!="grids"}),flush=True)
    return 0
if __name__=="__main__":sys.exit(main())
