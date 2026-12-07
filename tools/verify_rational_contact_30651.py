"""Offline exact-rational separation proof for the nine recorded yaw pairs.

Inputs are the binary floats reconstructed from Godot full-precision JSON.
Only linear relative translation and constant world-Y rotation are supported.
A successful proof covers [0, upper_s], not only the unresolved tail.
This is not a proof for all mesh pairs or a runtime contact solver.
"""
from fractions import Fraction as F
from pathlib import Path
import json
import sys

def vec(v): return tuple(F(float(x)) for x in v)
def add(a,b): return tuple(x+y for x,y in zip(a,b))
def sub(a,b): return tuple(x-y for x,y in zip(a,b))
def mul(a,k): return tuple(x*k for x in a)
def dot(a,b): return sum(x*y for x,y in zip(a,b))
def cross(a,b): return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
def l1(a): return sum(map(abs,a))
def sincos(x):
    assert abs(x)<1
    s,c,st,ct=x,F(1),x,F(1)
    for k in range(1,9):
        st *= -x*x/((2*k)*(2*k+1)); ct *= -x*x/((2*k-1)*(2*k))
        s+=st; c+=ct
    err=max(abs(st*x*x/(18*19)),abs(ct*x*x/(17*18)))
    # Exact rounding, then include its error and alternating remainder.
    q=10**24
    sr,cr=F(round(s*q),q),F(round(c*q),q)
    return sr,cr,err+max(abs(s-sr),abs(c-cr))

def certify(m,lo,hi,limit=65536):
    a,b=[vec(p) for p in m['a']],[vec(p) for p in m['b']]
    o,v,wa,wb=(vec(m[k]) for k in ('offset','velocity','wa','wb'))
    lo,hi=F(float(lo)),F(float(hi))
    assert len(a)==len(b)==3 and all(len(p)==3 for p in a+b+[o,v,wa,wb])
    assert 0<=lo<=hi<=F(1,5)+F(1,10**15) and wa[0]==wa[2]==wb[0]==wb[2]==0
    ra=max(abs(p[0])+abs(p[2]) for p in a); rb=max(abs(p[0])+abs(p[2]) for p in b)
    spin=abs(wa[1])*ra+abs(wb[1])*rb
    def pose(t):
        out=[]; errors=[]
        for mesh,w,r in ((a,wa,ra),(b,wb,rb)):
            sn,cs,e=sincos(w[1]*t)
            out.append([(cs*x+sn*z,y,-sn*x+cs*z) for x,y,z in mesh]); errors.append(e*r)
        return out[0],[add(p,add(o,mul(v,t))) for p in out[1]],sum(errors)
    stack=[(lo,hi)]; nodes=0; leaves=0; margin=None
    while stack:
        if nodes>=limit: return {'status':'UNRESOLVED','nodes':nodes,'reason':'BUDGET'}
        l,h=stack.pop(); mid=(l+h)/2; nodes+=1
        aa,bb,err=pose(mid)
        ea=[sub(aa[(i+1)%3],aa[i]) for i in range(3)]; eb=[sub(bb[(i+1)%3],bb[i]) for i in range(3)]
        na,nb=cross(ea[0],ea[1]),cross(eb[0],eb[1])
        axes=[na,nb]+[cross(na,e) for e in ea]+[cross(nb,e) for e in eb]+[cross(x,y) for x in ea for y in eb]
        best=F(0)
        for raw in axes:
            scale=l1(raw)
            if not scale: continue
            n=mul(raw,1/scale); pa=[dot(p,n) for p in aa]; pb=[dot(p,n) for p in bb]
            gap=max(min(pa)-max(pb),min(pb)-max(pa))
            horizontal=abs(n[0])+abs(n[2])
            # The arbitrary fixed axis need not be a true face normal:
            # any strictly separating projection suffices. Enclose both
            # Taylor error and maximum projected motion from midpoint.
            bound=horizontal*err+(abs(dot(n,v))+horizontal*spin)*(h-l)/2
            best=max(best,gap-bound)
        if best>0:
            leaves+=1; margin=best if margin is None else min(margin,best); continue
        if h-l<=F(1,10**14): return {'status':'UNRESOLVED','nodes':nodes,'reason':'TIME_RESOLUTION'}
        stack.extend(((mid,h),(l,mid)))
    return {'status':'CERTIFIED_SEPARATED','nodes':nodes,'leaves':leaves,'margin_floor_1e24':str(margin*10**24//1)}

def fixtures():
    a=[[0,0,0],[2,0,0],[0,2,0]]; z=[0,0,0]
    m=dict(a=a,b=a,offset=[0,0,1],velocity=z,wa=z,wb=z)
    assert certify(m,0,.2)['status']=='CERTIFIED_SEPARATED'
    m['offset']=z
    assert certify(m,0,0)['status']=='UNRESOLVED'
    m.update(offset=[0,0,1],velocity=[0,0,-10])
    assert certify(m,0,.2)['status']=='UNRESOLVED'
    assert certify(m,0,.2,limit=0)['reason']=='BUDGET'
    # Pure yaw preserves vertical separation even when swept XZ overlaps.
    m.update(offset=[0,0,0],velocity=z,wa=[0,-.4,0],wb=[0,.6,0])
    m['b']=[[0,3,0],[2,3,0],[0,5,0]]
    assert certify(m,0,.2)['status']=='CERTIFIED_SEPARATED'

def main(path):
    fixtures()
    records=[]
    for line in path.read_text().splitlines():
        if line.startswith("HYPER30651_FULL_INTERVAL_PROBE "):
            q=json.loads(line.split(" ",1)[1])
            records.extend(("full",q["weather"],q["report"]["index"],u) for u in q["report"]["uncertain_pairs"])
        elif line.startswith("HYPER30651_SHORT_UNCERTAINTY "):
            q=json.loads(line.split(" ",1)[1])
            records.extend(("short",q["weather"],q["index"],u) for u in q["pairs"])
    expected={("full","dry",2,11850,16617),("full","dry",2,11853,16617),
              ("full","dry",9,11850,16614),("full","dry",18,11853,16615),
              ("full","dry",18,11850,16615),("full","wet",2,11850,16617),
              ("full","wet",2,11853,16617),("short","dry",16,6410,16620),
              ("short","dry",16,6410,16627)}
    assert len(records)==9 and {(s,w,i,*u["pair"]) for s,w,i,u in records}==expected
    results=[]
    for scope,weather,index,u in records:
        r=certify(u["motion"],0,u["upper_s"])
        results.append(dict(scope=scope,weather=weather,index=index,pair=u["pair"],begin_s=0,upper_s=u["upper_s"],original_lower_s=u["lower_s"],**r))
    report={"fixtures":5,"cases":len(results),"certified":sum(r["status"]=="CERTIFIED_SEPARATED" for r in results),"rows":results}
    (path.parent/"rational-forensics.json").write_text(json.dumps(report,indent=2)+"\n")
    print("HYPER30651_RATIONAL_FORENSICS "+json.dumps(report))
    assert report["certified"]==9, "continuous separation not established for all nine pairs"

if __name__=="__main__":
    main(Path(sys.argv[1]))
