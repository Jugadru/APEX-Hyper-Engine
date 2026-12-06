"""IPC Toolkit wheel comparison. Safe-step and raw TOI metrics are not equivalent."""
import sys, json, time, math
from pathlib import Path
import numpy as np
import ipctk
from oracle import heights, verdict
mode=sys.argv[1]
out=Path(sys.argv[2])
assert mode in ("ipc-raw","ipc-additive")
solver=ipctk.AdditiveCCD(max_iterations=1000000) if mode=="ipc-additive" else None
calls=0
def p(x): return np.array(x,dtype=np.float64)
def query(vf,a,b,ms=0):
    global calls
    calls+=1
    fn=("point_triangle_ccd" if vf else "edge_edge_ccd")
    if solver is None:
        result=getattr(ipctk.tight_inclusion,fn)(*a,*b,min_distance=ms,tmax=1.,tolerance=1e-6,max_iterations=1000000,no_zero_toi=False)
    else:
        result=getattr(solver,fn)(*a,*b,min_distance=ms,tmax=1.)
    hit,t=bool(result[0]),float(result[1])
    if hit and not (math.isfinite(t) and 0<=t<=1): raise RuntimeError("invalid TOI")
    return hit,t if hit else math.inf
def fixtures():
    a,b,c=p((0,0,0)),p((2,0,0)),p((0,0,2))
    for y,m in [(-1,0),(.5,0),(0,0),(.125,.25)]:
        yield [(True,[p((.25,1,.25)),a,b,c],[p((.25,y,.25)),a,b,c],m)]
    e,f=p((-1,0,0)),p((1,0,0))
    for z,m in [(-1,0),(.5,0),(0,0),(.125,.25)]:
        yield [(False,[e,f,p((0,-1,1)),p((0,1,1))],[e,f,p((0,-1,z)),p((0,1,z))],m)]
    t=[a,b,c]
    for h0,h1 in heights():
        b0=[x+p((0,float(h0),0)) for x in t]
        b1=[x+p((0,float(h1),0)) for x in t]
        q=[]
        for i in range(3):
            q += [(True,[t[i],*b0],[t[i],*b1],0),(True,[b0[i],*t],[b1[i],*t],0)]
            for j in range(3):
                k=(i+1)%3;l=(j+1)%3
                q.append((False,[t[i],t[k],b0[j],b0[l]],[t[i],t[k],b1[j],b1[l]],0))
        yield q
start=time.perf_counter(); rows=[]
for i,qs in enumerate(fixtures()):
    hits=[query(*q) for q in qs]
    ts=[t for hit,t in hits if hit]
    row=dict(id=i,observed_hit=int(bool(ts)),observed_toi=min(ts) if ts else "inf")
    rows.append(row); print("IPC_FIXTURE",json.dumps(row),flush=True)
assert calls==2048
r=verdict(rows,mode)
r.update(queries=calls,elapsed_ms=(time.perf_counter()-start)*1000,semantics="conservative safe step; not exact TOI" if solver is not None else "raw Tight Inclusion, shared lineage")
out.write_text(json.dumps(r,indent=2)+"\n");print(json.dumps(r),flush=True)
# Failure remains visible even for a safe-step solver whose contract differs.
sys.exit(0 if r["status"]=="PASS" else 1)
