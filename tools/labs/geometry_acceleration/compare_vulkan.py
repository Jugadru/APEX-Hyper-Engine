"""GAL-11: Vulkan software or physical backend explicitly identified; exact region lookup."""
from measure import EXE, OUT, SCALES, REPS, require, save, run, rows, summary
import hashlib,json,os,sys,statistics
from pathlib import Path
NAMES=("cpu_serial","cpu_static_fresh_threads","vulkan_mapped")
def main():
    cpus=sorted(os.sched_getaffinity(0))[:4];require(len(cpus)>=2,"CPU set")
    os.sched_setaffinity(0,set(cpus));root=OUT.parent
    prior=json.loads((root/"report.json").read_text())
    for p in ("layouts","simd","ispc","memory","cache","threads","scheduler","profile","spatial"):
        require(json.loads((root/p/"report.json").read_text())["status"]=="PASS","prior gate "+p)
    require(prior["status"]=="PASS" and json.loads((root/"environment.json").read_text())["cpu_affinity"]==[cpus[0]],"baseline CPU")
    spv=Path(sys.argv[3]).resolve()
    expected={x["inventory"]["vehicles"]:x["inventory"] for x in prior["grids"]}
    def invoke(args,log,timeout=600):
        s=run([EXE,spv,*args],log,timeout=timeout)
        require("GAL_VK_VALIDATION_ERROR" not in s,"Vulkan validation")
        return s
    log=invoke(["--directed"],"directed.log")
    d=rows(log,"GAL_GPU_DIRECTED");dev=rows(log,"GAL_VK_DEVICE")
    require(d==[dict(status="PASS",historical=192,tail=13,mixed=256,partition_epochs=32,spatial_adversarial=8,comparisons=1002)] and len(dev)==1,"directed gate")
    dev=dev[0];require(dev["float64"] is True and dev["type"] in (1,2,3,4),"device class")
    require(dev["type"]==4,"dedicated CI must use software Vulkan")
    def same_device(x):
        require(all(x[k]==dev[k] for k in ("name","type","vendor","device","driver","api","float64","timestamp_bits","memory_flags")),"device identity")
    results=[]
    for p in (0,1):
      for n in SCALES:
        log=invoke([n,p],f"grid-{p}-{n}.log",900)
        data=rows(log,"GAL_GPU_SAMPLE");inv=rows(log,"GAL_GPU_INVENTORY");dv=rows(log,"GAL_VK_DEVICE")
        require(len(inv)==len(dv)==1 and len(data)==3*REPS,"inventory");inv=inv[0];same_device(dv[0])
        for key in ("vehicles","triangles","components","degenerate","input_hash","output_hash"):
            require(inv[key]==expected[n][key],"reference "+key)
        require(inv["profile"]==p and inv["changed_rounds"]==REPS,"motion")
        universe=inv["triangles"]*6
        require([(x["round"],x["arm"]) for x in data]==[(i,(i+(2-k if i//3%2 else k))%3) for i in range(REPS) for k in range(3)],"schedule")
        for i in range(REPS):
            group=data[i*3:i*3+3]
            require(len({(x["hit_hash"],x["hits"],x["sweep_ns"]) for x in group})==1,"paired parity")
        for x in data:
            require(x["equal"] is True and x["vehicles"]==n and x["profile"]==p and x["ns"]>0 and x["checks"]==universe and 0<=x["hits"]<=universe and x["sweep_ns"]>0,"coverage")
            if x["arm"]==2:
                require(min(x["pack_ns"],x["dispatch_ns"],x["read_ns"])>0 and x["pack_ns"]+x["dispatch_ns"]+x["read_ns"]<=x["ns"],"phase accounting")
                require(x["device_ns"]>=0,"timestamp")
            else:require(x["pack_ns"]==x["dispatch_ns"]==x["read_ns"]==x["device_ns"]==0,"CPU timing")
        arms={}
        for j,name in enumerate(NAMES):
            samples=[x for x in data if x["arm"]==j]
            mem=rows(invoke(["--memory",n,p,j],f"mem-{p}-{n}-{j}.log"),"GAL_GPU_RESOURCE")
            require(len(mem)==1,"resource");m=mem[0]
            require(m["vehicles"]==n and m["profile"]==p and m["arm"]==j and m["rss_kib"]>0 and m["host_result_capacity_bytes"]>0,"resource inventory")
            require((m["vulkan_allocated_bytes"]>0)==(j==2) and (m["setup_ns"]>0)==(j==2),"setup")
            if j==2:require(m["vulkan_allocated_bytes"]>=inv["triangles"]*48+n*6*48+universe*4,"buffer accounting")
            arms[name]=dict(stats=summary([x["ns"] for x in samples],inv["triangles"]),memory=m,
                combined=summary([x["ns"]+x["sweep_ns"] for x in samples],inv["triangles"]),
                pack_p50_ns=statistics.median(x["pack_ns"] for x in samples),
                dispatch_p50_ns=statistics.median(x["dispatch_ns"] for x in samples),
                read_p50_ns=statistics.median(x["read_ns"] for x in samples),
                device_timestamp_p50_ns=statistics.median(x["device_ns"] for x in samples) if j==2 and dev["timestamp_bits"] else None)
        base=arms["cpu_serial"];best=min(arms[k]["stats"]["p50_ns"] for k in NAMES[:2])
        for arm in arms.values():
            arm["speedup_vs_serial"]=base["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["speedup_vs_best_cpu"]=best/arm["stats"]["p50_ns"]
            arm["p95_ratio"]=arm["stats"]["p95_ns"]/base["stats"]["p95_ns"]
            arm["p99_ratio"]=arm["stats"]["p99_ns"]/base["stats"]["p99_ns"]
            arm["rss_ratio"]=arm["memory"]["rss_kib"]/base["memory"]["rss_kib"]
        row=dict(status="PASS",inventory=inv,arms=arms,oracle_checks=universe*REPS)
        results.append(row);print("GAL_GPU_GRID "+json.dumps(row),flush=True)
    report=dict(status="PASS",scope="Vulkan CPU software driver binary64 region lookup only",device=dev,directed=d[0],grids=results,timed_queries=12*3*REPS,oracle_checks=sum(x["oracle_checks"] for x in results),physical_gpu="NOT_RUN",discrete_transfer="NOT_RUN",gpu_promotion="BLOCKED",external_device_memory="NOT_RUN",original_meshes="NOT_RUN",spirv_sha256=hashlib.sha256(spv.read_bytes()).hexdigest(),executable_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest(),pmu=prior["pmu"])
    save("report.json",report)
    print("GAL_11 "+json.dumps({k:v for k,v in report.items() if k!="grids"}),flush=True)
    return 0
if __name__=="__main__":sys.exit(main())
