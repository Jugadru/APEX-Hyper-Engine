"""GAL-12 full dynamic sweep + exact spatial lookup, strong and paired weak scaling."""
from measure import EXE, OUT, SCALES, REPS, require, save, run, rows, summary
import hashlib,json,os,sys,statistics
from pathlib import Path
GRID=(*SCALES,96,128)
NAMES=("original","serial_split","serial_fused","static2_split","static4_split","dynamic2_split","dynamic4_split","dynamic2_fused","dynamic4_fused")
WORKERS=(1,1,1,2,4,2,4,2,4)
def main():
    cpus=sorted(os.sched_getaffinity(0))[:4];require(len(cpus)>=2,"CPU set")
    os.sched_setaffinity(0,set(cpus));root=OUT.parent
    prior=json.loads((root/"report.json").read_text())
    for p in ("layouts","simd","ispc","memory","cache","threads","scheduler","profile","spatial","vulkan"):
        require(json.loads((root/p/"report.json").read_text())["status"]=="PASS","prior gate "+p)
    require(prior["status"]=="PASS" and json.loads((root/"environment.json").read_text())["cpu_affinity"]==[cpus[0]],"baseline CPU")
    expected={x["inventory"]["vehicles"]:x["inventory"] for x in prior["grids"]}
    active=[j for j in range(9) if len(cpus)>=4 or j not in (4,6,8)]
    count=len(active)
    d=rows(run([EXE,"--directed"],"directed.log",300),"GAL_GRID_DIRECTED")
    directed=dict(status="PASS",historical=192,tail=13,mixed=256,partition_epochs=32,spatial_adversarial=8,extended_shapes=4,invalid_rejections=2,comparisons=497*(count-1),supported=active)
    require(d==[directed],"directed gate")
    san=json.loads((root/"grid-sanitizers.json").read_text())
    require(san==dict(status="PASS",tsan="PASS",asan_ubsan="PASS",scope="directed suite"),"sanitizer gate")
    def read(p):
        q=Path(p)
        return q.read_text().strip() if q.exists() else None
    cgroup={k:read("/sys/fs/cgroup/"+k) for k in ("cpu.max","memory.max","cpuset.cpus.effective","memory.current","memory.events","cpu.stat")}
    topology={str(c):{k:read(f"/sys/devices/system/cpu/cpu{c}/topology/{k}") for k in ("core_id","physical_package_id","thread_siblings_list")} for c in cpus}
    save("environment.json",dict(logical_cpus=cpus,topology=topology,cgroup_before=cgroup))
    results=[];extended={}
    for profile in (0,1):
      for n in GRID:
        log=run([EXE,n,profile],f"grid-{profile}-{n}.log",timeout=1200)
        data=rows(log,"GAL_GRID_SAMPLE");inv=rows(log,"GAL_GRID_INVENTORY")
        require(len(inv)==1 and len(data)==count*REPS,"sample inventory");inv=inv[0]
        require(inv["vehicles"]==n and inv["profile"]==profile and inv["triangles"]==n*28928 and inv["components"]==n*98 and inv["degenerate"]==n*288 and inv["changed_rounds"]==REPS,"full motion / geometry inventory")
        if n in expected:
            for key in ("vehicles","triangles","components","degenerate","input_hash","output_hash"):
                require(inv[key]==expected[n][key],"frozen reference "+key)
        else:
            pair=(inv["input_hash"],inv["output_hash"])
            if n in extended:require(extended[n]==pair,"extended profile-independent static reference")
            else:extended[n]=pair
        prefix=min(n,64)
        require(inv["prefix_vehicles"]==prefix and inv["prefix_input_hash"]==expected[prefix]["input_hash"] and inv["prefix_output_hash"]==expected[prefix]["output_hash"],"unchanged prefix")
        universe=inv["triangles"]*6
        require([(x["round"],x["arm"]) for x in data]==[(i,active[(i+(count-1-k if i//count%2 else k))%count]) for i in range(REPS) for k in range(count)],"schedule")
        for i in range(REPS):
            group=data[i*count:(i+1)*count]
            require(len({(x["hit_hash"],x["hits"]) for x in group})==1,"round parity")
        for x in data:
            require(x["equal"] is True and x["vehicles"]==n and x["profile"]==profile and x["ns"]>0 and x["checks"]==universe and 0<=x["hits"]<=universe,"full parity")
            require(x["sweep_ns"]+x["lookup_ns"]+x["fused_ns"]==x["ns"],"phase accounting")
            if x["arm"] in (2,7,8):require(x["sweep_ns"]==x["lookup_ns"]==0 and x["fused_ns"]>0,"fused phase")
            else:require(x["fused_ns"]==0 and min(x["sweep_ns"],x["lookup_ns"])>0,"split phases")
        arms={}
        for j in active:
            selected=[x for x in data if x["arm"]==j]
            mem=rows(run([EXE,"--memory",n,profile,j],f"mem-{profile}-{n}-{j}.log",timeout=300),"GAL_GRID_RESOURCE")
            require(len(mem)==1,"resource");m=mem[0]
            require(m["vehicles"]==n and m["profile"]==profile and m["arm"]==j and m["peak_rss_kib"]>0 and m["retained_bytes"]>0,"memory")
            if j:
                require(m["prep_ns_single"]>0 and m["prep_new_calls"]>0 and m["prep_new_bytes"]>=inv["triangles"]*(48+6*4) and m["retained_bytes"]>=inv["triangles"]*(48+6*4),"worst-case reserved capacities")
                require(m["first_new_calls"]==m["first_new_bytes"]==m["steady_new_calls"]==m["steady_new_bytes"]==0,"no recurring allocation after preparation")
            else:require(m["prep_new_calls"]==m["prep_new_bytes"]==0 and m["steady_new_calls"]>0 and m["steady_new_bytes"]>=inv["triangles"]*48,"fresh original")
            require((m["pool_startup_ns_single"]>0)==(j>=3),"pool startup")
            arms[NAMES[j]]=dict(stats=summary([x["ns"] for x in selected],inv["triangles"]),memory=m,
                sweep_p50_ns=statistics.median(x["sweep_ns"] for x in selected),lookup_p50_ns=statistics.median(x["lookup_ns"] for x in selected),
                fused_p50_ns=statistics.median(x["fused_ns"] for x in selected),
                checks_per_s=universe*1e9/statistics.median(x["ns"] for x in selected),
                median_ns_per_vehicle=statistics.median(x["ns"] for x in selected)/n)
        base=arms["original"]
        for j in active:
            arm=arms[NAMES[j]];matching=arms["serial_fused" if j in (2,7,8) else "serial_split"]
            arm["speedup_vs_original"]=base["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["strong_speedup"]=matching["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["logical_worker_efficiency"]=arm["strong_speedup"]/WORKERS[j]
            arm["p95_ratio"]=arm["stats"]["p95_ns"]/base["stats"]["p95_ns"]
            arm["p99_ratio"]=arm["stats"]["p99_ns"]/base["stats"]["p99_ns"]
            arm["rss_ratio"]=arm["memory"]["peak_rss_kib"]/base["memory"]["peak_rss_kib"]
            if j>=5:
                arm["speedup_vs_static_same_width"]=arms["static2_split" if WORKERS[j]==2 else "static4_split"]["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
        row=dict(status="PASS",inventory=inv,arms=arms,oracle_checks=universe*REPS)
        results.append(row);print("GAL_GRID_RESULT "+json.dumps(row),flush=True)
    weak=[]
    for p in (0,1):
        by_n={x["inventory"]["vehicles"]:x for x in results if x["inventory"]["profile"]==p}
        for j in active:
            if j<3:continue
            w=WORKERS[j];serial="serial_fused" if j in (7,8) else "serial_split"
            for n in GRID:
                if w*n not in by_n:continue
                a=by_n[n]["arms"][serial]["stats"]["p50_ns"];b=by_n[n*w]["arms"][NAMES[j]]["stats"]["p50_ns"]
                weak.append(dict(profile=p,arm=NAMES[j],serial_vehicles=n,parallel_vehicles=n*w,workers=w,weak_efficiency=a/b))
    eligible=[]
    for j in active:
        if j<3:continue
        name=NAMES[j]
        if all(x["arms"][name]["speedup_vs_original"]>=1.10 and x["arms"][name]["strong_speedup"]>=1.10 and x["arms"][name]["p95_ratio"]<=1.05 and x["arms"][name]["p99_ratio"]<=1.05 and x["arms"][name]["rss_ratio"]<=1.0 and (j<5 or x["arms"][name]["speedup_vs_static_same_width"]>=1.10) for x in results if x["inventory"]["vehicles"]>=24):eligible.append(name)
    report=dict(status="PASS",scope="synthetic sweep plus exact spatial queries, not race simulation",directed=directed,sanitizers=san,grids=results,weak_scaling=weak,timed_queries=16*count*REPS,oracle_rounds=16*REPS,oracle_checks=sum(x["oracle_checks"] for x in results),eligible=eligible,logical_cpus=cpus,unsupported={NAMES[j]:"NOT_RUN" for j in range(9) if j not in active},cgroup_after={k:read("/sys/fs/cgroup/"+k) for k in cgroup},executable_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest(),original_meshes="NOT_RUN",physical_gpu="NOT_RUN",pmu=prior["pmu"])
    save("report.json",report)
    print("GAL_12 "+json.dumps({k:v for k,v in report.items() if k not in ("grids","weak_scaling")}),flush=True)
    return 0
if __name__=="__main__":sys.exit(main())
