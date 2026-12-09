"""GAL-10: full-corpus exact spatial range-query comparison, not collision detection."""
from measure import EXE, OUT, SCALES, REPS, require, save, run, rows, summary
import hashlib,json,os,sys,statistics
NAMES=("exhaustive","ordinal_blocks","ordinal_tree","morton_persistent","morton_rebuild")
def main():
    cpus=sorted(os.sched_getaffinity(0))[:4];require(len(cpus)>=2,"CPU set")
    os.sched_setaffinity(0,set(cpus));root=OUT.parent
    prior=json.loads((root/"report.json").read_text())
    for p in ("layouts","simd","ispc","memory","cache","threads","scheduler","profile"):
        require(json.loads((root/p/"report.json").read_text())["status"]=="PASS","prior gate "+p)
    require(prior["status"]=="PASS" and json.loads((root/"environment.json").read_text())["cpu_affinity"]==[cpus[0]],"baseline CPU")
    expected={x["inventory"]["vehicles"]:x["inventory"] for x in prior["grids"]}
    directed=rows(run([EXE,"--directed"],"directed.log"),"GAL_SPATIAL_DIRECTED")
    require(directed==[dict(status="PASS",historical=192,tail=13,mixed=256,partition_epochs=32,spatial_adversarial=8,comparisons=501*4)],"directed parity")
    sanitizer=json.loads((root/"spatial-sanitizer.json").read_text())
    require(sanitizer==dict(status="PASS",scope="ASan and UBSan directed fixtures"),"sanitizer gate")
    results=[]
    for profile in (0,1):
      for n in SCALES:
        log=run([EXE,n,profile],f"grid-{profile}-{n}.log",timeout=900)
        data=rows(log,"GAL_SPATIAL_SAMPLE");inv=rows(log,"GAL_SPATIAL_INVENTORY");oracle=rows(log,"GAL_SPATIAL_ORACLE")
        require(len(inv)==1 and len(data)==5*REPS and len(oracle)==REPS,"inventory");inv=inv[0]
        for key in ("vehicles","triangles","components","degenerate","input_hash","output_hash"):
            require(inv[key]==expected[n][key],"reference "+key)
        require(inv["profile"]==profile and inv["changed_rounds"]==REPS and inv["probes_per_vehicle"]==6,"motion / query inventory")
        universe=inv["triangles"]*6
        require([x["round"] for x in oracle]==list(range(REPS)) and all(x["vehicles"]==n and x["profile"]==profile and x["checks"]==universe and 0<=x["hits"]<=universe and x["sweep_ns"]>0 for x in oracle),"exhaustive coverage")
        require([(x["round"],x["arm"]) for x in data]==[(i,(i+(4-k if i//5%2 else k))%5) for i in range(REPS) for k in range(5)],"schedule")
        for x in data:
            o=oracle[x["round"]]
            require(x["equal"] is True and x["vehicles"]==n and x["profile"]==profile and x["ns"]>0 and x["update_ns"]>=0 and x["lookup_ns"]>=0 and x["update_ns"]+x["lookup_ns"]==x["ns"],"phase parity")
            require(x["checks"]>=0 and x["culled"]>=0 and x["checks"]+x["culled"]==universe and x["hits"]==o["hits"] and x["hit_hash"]==o["hit_hash"] and x["hits"]<=x["checks"],"exact candidate accounting")
            if x["arm"]==0:require(x["checks"]==universe and x["culled"]==x["visits"]==0,"linear reference")
            else:require(x["visits"]>0,"index visited")
        arms={}
        for j,name in enumerate(NAMES):
            selected=[x for x in data if x["arm"]==j]
            mem=rows(run([EXE,"--memory",n,profile,j],f"mem-{profile}-{n}-{j}.log",timeout=300),"GAL_SPATIAL_RESOURCE")
            require(len(mem)==1,"resource row");m=mem[0]
            require(m["vehicles"]==n and m["profile"]==profile and m["arm"]==j and m["peak_rss_kib"]>0 and m["retained_bytes"]>0,"resource")
            arms[name]=dict(stats=summary([x["ns"] for x in selected],inv["triangles"]),memory=m,
                lookup=summary([x["lookup_ns"] for x in selected],inv["triangles"]),
                update_p50_ns=statistics.median(x["update_ns"] for x in selected),
                exact_checks=sum(x["checks"] for x in selected),culled=sum(x["culled"] for x in selected),visits=sum(x["visits"] for x in selected),hits=sum(x["hits"] for x in selected),
                check_fraction=sum(x["checks"] for x in selected)/(REPS*universe),
                combined_sweep_and_spatial=summary([oracle[x["round"]]["sweep_ns"]+x["ns"] for x in selected],inv["triangles"]))
        base=arms[NAMES[0]]
        for arm in arms.values():
            arm["speedup_vs_scan"]=base["stats"]["p50_ns"]/arm["stats"]["p50_ns"]
            arm["combined_speedup"]=base["combined_sweep_and_spatial"]["p50_ns"]/arm["combined_sweep_and_spatial"]["p50_ns"]
            arm["p95_ratio"]=arm["stats"]["p95_ns"]/base["stats"]["p95_ns"]
            arm["p99_ratio"]=arm["stats"]["p99_ns"]/base["stats"]["p99_ns"]
            arm["rss_ratio"]=arm["memory"]["peak_rss_kib"]/base["memory"]["peak_rss_kib"]
        row=dict(status="PASS",inventory=inv,arms=arms,oracle_checks=sum(x["checks"] for x in oracle),common_sweep=summary([x["sweep_ns"] for x in oracle],inv["triangles"]))
        results.append(row);print("GAL_SPATIAL_GRID "+json.dumps(row),flush=True)
    eligible=[]
    for name in NAMES[1:]:
        if all(x["arms"][name]["speedup_vs_scan"]>=1.10 and x["arms"][name]["combined_speedup"]>=1.10 and x["arms"][name]["p95_ratio"]<=1.05 and x["arms"][name]["p99_ratio"]<=1.05 and x["arms"][name]["rss_ratio"]<=1.0 for x in results if x["inventory"]["vehicles"]>=24):eligible.append(name)
    report=dict(status="PASS",scope="exact range queries over unchanged synthetic swept boxes; not collision detection",directed=directed[0],sanitizer=sanitizer,grids=results,timed_queries=12*5*REPS,oracle_rounds=12*REPS,oracle_checks=sum(x["oracle_checks"] for x in results),eligible=eligible,executable_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest(),pmu=prior["pmu"],original_meshes="NOT_RUN",meshoptimizer="NOT_RUN")
    save("report.json",report)
    print("GAL_10 "+json.dumps({k:v for k,v in report.items() if k!="grids"}),flush=True)
    return 0
if __name__=="__main__":sys.exit(main())
