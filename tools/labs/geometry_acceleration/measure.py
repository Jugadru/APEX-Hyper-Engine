"""GAL-01 measurement and independent exact directed oracle (stdlib only)."""
import hashlib, json, math, os, platform, shutil, statistics, subprocess, sys
from fractions import Fraction as F
from pathlib import Path
EXE=Path(sys.argv[1]).resolve()
OUT=Path(sys.argv[2]).resolve()
OUT.mkdir(parents=True,exist_ok=True)
SCALES=(2,8,16,24,40,64)
REPS=101
def require(b,msg):
    if not b: raise RuntimeError(msg)
def save(name,obj):
    (OUT/name).write_text(json.dumps(obj,indent=2,allow_nan=False)+"\n")
def run(args,name,timeout=300):
    with (OUT/name).open("w") as log:
        p=subprocess.run(list(map(str,args)),stdout=log,stderr=subprocess.STDOUT,timeout=timeout)
    p.check_returncode()
    return (OUT/name).read_text()
def rows(s,tag):
    return [json.loads(x.split(" ",1)[1]) for x in s.splitlines() if x.startswith(tag+" ")]
def vec(x):
    return tuple(F(v) for v in x)
def trig(x):
    # Exact rational Taylor sums with rigorous Lagrange remainder for |x|<=1.
    require(abs(x)<=1,"Taylor domain")
    s,c=x,F(1)
    st,ct=x,F(1)
    for k in range(1,13):
        st *= -x*x/((2*k)*(2*k+1))
        ct *= -x*x/((2*k-1)*(2*k))
        s+=st;c+=ct
    # degree 25 / 24; both errors <= 1/25!
    return s,c,F(1,math.factorial(25))
def directed(log):
    cases=rows(log,"GAL_DIRECTED")
    require([x["id"] for x in cases]==list(range(192)),"directed inventory")
    checks=0; deg=0; yaw=0
    for q in cases:
        t=tuple(map(vec,q["triangle"]));o,v,a,w=map(vec,(q["o"],q["v"],q["a"],q["w"]))
        h=F(q["duration"]);b=vec(q["box"])
        deg+=len(set(t))<3
        require(0<=h<=F(1,2) and w[0]==w[2]==0,"directed scope")
        if w[1]==0:
            for p in t:
                for k in range(3):
                    ts=[F(0),h]
                    if a[k] and 0<-v[k]/a[k]<h: ts.append(-v[k]/a[k])
                    exact=[p[k]+o[k]+v[k]*z+a[k]*z*z/2 for z in ts]
                    require(b[k]<=min(exact) and max(exact)<=b[k+3],f"exact quadratic enclosure {q['id']}:{k}")
                    checks+=1
        else:
            yaw+=1
            # Bound each complete interval by the endpoint chord plus the
            # acceleration remainder M*(dt)^2/8; no sample-only separation.
            times=[h*i/16 for i in range(17)]
            trigvals=[trig(w[1]*z) for z in times]
            for p in t:
                x,y,z=p
                radius1=abs(x)+abs(z)
                centers=[]
                for time,(s,c,e) in zip(times,trigvals):
                    r=(c*x+s*z,y,-s*x+c*z)
                    centers.append(tuple(r[k]+o[k]+v[k]*time+a[k]*time*time/2 for k in range(3)))
                for j in range(16):
                    dt=times[j+1]-times[j]
                    for k in range(3):
                        rerr=radius1*trigvals[j][2] if k!=1 else F(0)
                        m=abs(a[k])+(w[1]**2*radius1 if k!=1 else F(0))
                        pad=rerr+m*dt*dt/8
                        lo=min(centers[j][k],centers[j+1][k])-pad
                        hi=max(centers[j][k],centers[j+1][k])+pad
                        require(b[k]<=lo and hi<=b[k+3],f"rational yaw chord enclosure {q['id']}:{j}:{k}")
                        checks+=1
    require(yaw==64 and deg>0,"directed coverage")
    return dict(status="PASS",cases=len(cases),exact_enclosure_checks=checks,yaw_cases=yaw,degenerate_cases=deg)
def summary(samples,triangles):
    xs=sorted(samples);med=statistics.median(xs)
    return dict(samples=len(xs),p50_ns=med,p95_ns=xs[math.ceil(.95*len(xs))-1],
        p99_ns=xs[math.ceil(.99*len(xs))-1],min_ns=xs[0],max_ns=xs[-1],
        median_absolute_deviation_ns=statistics.median(abs(x-med) for x in xs),
        triangles_per_s=triangles*1e9/med)
def main():
    cpus=sorted(os.sched_getaffinity(0))
    require(bool(cpus),"CPU affinity")
    os.sched_setaffinity(0,{cpus[0]})
    metadata=dict(platform=platform.platform(),python=sys.version,cpu_affinity_before=cpus,cpu_affinity=[cpus[0]],
        executable_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest(),scales=SCALES,
        warmups_per_arm=3,repetitions_per_arm=REPS,percentile_method="nearest rank",
        timer="steady_clock wall ns, includes output allocation, excludes validation/destruction",
        memory_scope="isolated Linux process peak RSS; ordinary C++ new/new[] calls measured separately",
        pmu_scope="optional independent process; includes setup and verification, not timed benchmark")
    save("environment.json",metadata)
    for name,path in (("cpuinfo.txt","/proc/cpuinfo"),("meminfo.txt","/proc/meminfo"),("perf-paranoid.txt","/proc/sys/kernel/perf_event_paranoid")):
        p=Path(path)
        if p.exists(): (OUT/name).write_text(p.read_text())
    cache={}
    for p in Path(f"/sys/devices/system/cpu/cpu{cpus[0]}/cache").glob("index*"):
        cache[p.name]={f:(p/f).read_text().strip() for f in ("level","type","size","coherency_line_size","shared_cpu_list") if (p/f).exists()}
    save("cache-topology.json",cache)
    proof=directed(run([EXE,"--directed"],"directed.log"))
    save("directed.json",proof);print("GAL_ORACLE "+json.dumps(proof),flush=True)
    reports=[]
    for n in SCALES:
        log=run([EXE,n],f"grid-{n}.log")
        data=rows(log,"GAL_SAMPLE");inv=rows(log,"GAL_INVENTORY")
        require(len(inv)==1 and len(data)==2*REPS,"sample accounting")
        inv=inv[0];tri=n*28928
        require(inv["vehicles"]==n and inv["triangles"]==tri and inv["components"]==n*98 and inv["degenerate"]==n*288,"full inventory")
        require(inv["input_coordinate_bytes"]==tri*72 and inv["output_capacity_bytes"]>=tri*48,"byte accounting")
        require(inv["ordinary_new_calls"]>=n and inv["ordinary_new_requested_bytes"]>=tri*48 and inv["process_peak_rss_kib"]>0,"allocation/RSS evidence")
        require(inv["warmups_per_arm"]==3 and inv["repetitions_per_arm"]==REPS,"protocol")
        require(all(x["vehicles"]==n and x["equal"] is True and x["ns"]>0 for x in data),"sample validity")
        require([(x["round"],x["arm"]) for x in data]==[(i,(k+i)%2) for i in range(REPS) for k in range(2)],"alternating schedule")
        arms=[summary([x["ns"] for x in data if x["arm"]==j],tri) for j in range(2)]
        ratio=max(a["p50_ns"] for a in arms)/min(a["p50_ns"] for a in arms)
        mad=max(a["median_absolute_deviation_ns"]/a["p50_ns"] for a in arms)
        # Preregistered A/A noise gate. No discarded measurements.
        status="PASS" if ratio<=1.20 and mad<=.15 else "INCONCLUSIVE"
        row=dict(status=status,inventory=inv,arms=arms,aa_median_ratio=ratio,max_relative_mad=mad)
        reports.append(row);print("GAL_GRID "+json.dumps(row),flush=True)
    perf=shutil.which("perf")
    pmu=dict(status="NOT_RUN",reason="perf unavailable")
    if perf:
        events="cycles,instructions,cache-references,cache-misses,L1-dcache-load-misses,LLC-load-misses"
        try:
            p=subprocess.run([perf,"stat","-x,", "-e",events,"--",str(EXE),"--counter","24"],
                text=True,capture_output=True,timeout=120)
            (OUT/"perf-stdout.log").write_text(p.stdout)
            (OUT/"perf-stat.csv").write_text(p.stderr)
            valid=p.returncode==0 and "<not" not in p.stderr and all(e in p.stderr for e in events.split(","))
            pmu=dict(status="PASS" if valid else "NOT_RUN",returncode=p.returncode,
                reason="separate process counters incl setup/validation" if valid else "PMU unavailable or unsupported; see raw diagnostic")
        except (OSError,subprocess.TimeoutExpired) as e:
            pmu=dict(status="NOT_RUN",reason=str(e))
    save("pmu.json",pmu)
    status="PASS" if all(x["status"]=="PASS" for x in reports) else "INCONCLUSIVE"
    report=dict(status=status,scope="synthetic full-inventory swept AABB scalar A/A; not CCD or a race",
        directed=proof,grids=reports,pmu=pmu,original_meshes="NOT_RUN",cross_platform="NOT_RUN",gpu="NOT_RUN")
    save("report.json",report)
    print("GAL_01 "+json.dumps(dict(status=status,grids=len(reports),timed_samples=len(reports)*REPS*2,
        directed=proof,pmu=pmu)),flush=True)
    return 0 if status=="PASS" else 1
if __name__=="__main__": sys.exit(main())
