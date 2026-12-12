"""Portable executable qualification. No third-party Python dependencies."""
import json, os, platform, subprocess, sys, statistics, math, hashlib
from pathlib import Path
EXE=Path(sys.argv[1]).resolve()
OUT=Path(sys.argv[2]);OUT.mkdir(parents=True,exist_ok=True)
LABEL=sys.argv[3]
GRID=(2,8,16,24,40,64,96,128)
NAMES=("original","scalar1","auto1","auto2","auto4","explicit_avx2")
def require(x,msg):
    if not x:raise RuntimeError(msg)
def invoke(args,name):
    p=subprocess.run([str(EXE),*map(str,args)],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=1800)
    (OUT/name).write_text(p.stdout,encoding="utf-8")
    require(p.returncode==0,f"{name}: {p.stdout[-1500:]}")
    return p.stdout
def rows(s,tag):
    return [json.loads(x[len(tag)+1:]) for x in s.splitlines() if x.startswith(tag+" ")]
def stats(values):
    a=sorted(values)
    return dict(p50_ns=statistics.median(a),p95_ns=a[math.ceil(.95*len(a))-1],p99_ns=a[math.ceil(.99*len(a))-1],min_ns=a[0],max_ns=a[-1])
def main():
    d=rows(invoke(["--directed"],"directed.log"),"GAL_PORTABLE_DIRECTED")
    require(len(d)==1,"directed inventory");d=d[0]
    active=list(range(6 if d["avx2"] else 5));count=len(active)
    require(d["status"]=="PASS" and d["cases"]==497 and d["comparisons"]==497*(count-1) and d["invalid_rejections"]==11 and d["independent_sessions"]==2,"directed")
    expected_arch="arm64" if LABEL.endswith("arm") else "x86_64"
    actual=platform.machine().lower()
    require(actual in (("arm64","aarch64") if expected_arch=="arm64" else ("amd64","x86_64")),"native architecture")
    if expected_arch=="arm64" or LABEL=="windows-msvc":require(not d["avx2"],"scalar fallback expected")
    if LABEL.startswith("linux-x64"):require(d["avx2"],"AVX2 x64 required")
    results=[]
    for p in (0,1):
      for n in GRID:
        raw=invoke([n,p],f"grid-{p}-{n}.log")
        inv=rows(raw,"GAL_PORTABLE_INVENTORY");o=rows(raw,"GAL_PORTABLE_ORACLE");s=rows(raw,"GAL_PORTABLE_SAMPLE")
        require(len(inv)==1 and len(o)==101 and len(s)==101*count,"inventory");inv=inv[0]
        require(inv["vehicles"]==n and inv["profile"]==p and inv["triangles"]==n*28928 and inv["components"]==n*98 and inv["degenerate"]==n*288 and inv["changed_rounds"]==101,"full workload")
        require([x["round"] for x in o]==list(range(101)) and all(x["checks"]==n*28928*6 and 0<=x["hits"]<=x["checks"] for x in o),"oracle")
        require([(x["round"],x["arm"]) for x in s]==[(i,active[(i+(count-1-k if i//count%2 else k))%count]) for i in range(101) for k in range(count)],"schedule")
        require(all(x["equal"] is True and x["ns"]>0 for x in s),"parity")
        arms={}
        for j in active:
            m=rows(invoke(["--memory",n,p,j],f"mem-{p}-{n}-{j}.log"),"GAL_PORTABLE_RESOURCE")
            require(len(m)==1,"resource");m=m[0]
            require(m["vehicles"]==n and m["profile"]==p and m["arm"]==j and m["peak_bytes"]>0 and (m["retained_bytes"]>=n*28928*72 if j else m["retained_bytes"]==0),"memory")
            st=stats([x["ns"] for x in s if x["arm"]==j]);st["triangles_per_second"]=n*28928*1e9/st["p50_ns"]
            arms[NAMES[j]]=dict(stats=st,memory=m)
        row=dict(inventory=inv,oracle=o,arms=arms)
        results.append(row)
        print("GAL_PORTABLE_GRID "+json.dumps(dict(inventory=inv,arms=arms)),flush=True)
    report=dict(status="PASS",label=LABEL,system=platform.platform(),machine=actual,logical_cpus=os.cpu_count(),directed=d,grids=results,timed_queries=16*101*count,exe_sha256=hashlib.sha256(EXE.read_bytes()).hexdigest(),avx2="PASS" if d["avx2"] else "NOT_RUN",allocation_coverage="NOT_RUN",pmu="NOT_RUN")
    (OUT/"report.json").write_text(json.dumps(report,indent=2),encoding="utf-8")
    print("GAL_PORTABLE "+json.dumps({k:v for k,v in report.items() if k!="grids"}),flush=True)
if __name__=="__main__":main()
