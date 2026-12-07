"""Compare experimental component temporal search against frozen flat oracle.
Independent strict Decimal witness at candidate upper, rational proof of every
applied refinement. No sample-based separation or silent fallback.
"""
import hashlib
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import sys
from decimal import Decimal as D, localcontext
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from verify_rational_contact_30651 import certify

def sub(a,b): return tuple(x-y for x,y in zip(a,b))
def add(a,b): return tuple(x+y for x,y in zip(a,b))
def mul(a,k): return tuple(x*k for x in a)
def dot(a,b): return sum(x*y for x,y in zip(a,b))
def cross(a,b): return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
def sincos(x):
    ss,cc=x,D(1)
    st,ct=x,D(1)
    for k in range(1,30):
        st *= -x*x/D((2*k)*(2*k+1))
        ct *= -x*x/D((2*k-1)*(2*k))
        ss+=st; cc+=ct
    return ss,cc
def pose(m,t):
    a,b=[],[]
    for key,w,out in (("a","wa",a),("b","wb",b)):
        assert m[w][0]==m[w][2]==0 and abs(m[w][1]*t)<1
        sn,cs=sincos(m[w][1]*t)
        for x,y,z in m[key]:out.append((cs*x+sn*z,y,-sn*x+cs*z))
    shift=add(m["offset"],mul(m["velocity"],t))
    return a,[add(x,shift) for x in b]
def inside(p,t,n):
    scale=dot(n,n)
    return scale!=0 and all(dot(cross(sub(t[(i+1)%3],t[i]),sub(p,t[i])),n)>scale*D("1e-16") for i in range(3))
def segment_face(a,b,t):
    n=cross(sub(t[1],t[0]),sub(t[2],t[0]))
    n2=dot(n,n)
    if not n2:return False
    d0,d1=dot(n,sub(a,t[0])),dot(n,sub(b,t[0]))
    guard=n2.sqrt()*D("1e-14")
    if not ((d0>guard and d1<-guard) or (d1>guard and d0<-guard)):return False
    return inside(add(a,mul(sub(b,a),d0/(d0-d1))),t,n)
def independent(m,t):
    with localcontext() as ctx:
        ctx.prec=60
        m={k:([tuple(D(x) for x in p) for p in v] if k in ("a","b") else tuple(D(x) for x in v)) for k,v in m.items()}
        a,b=pose(m,D(t))
        return any(segment_face(x[i],x[(i+1)%3],y) for x,y in ((a,b),(b,a)) for i in range(3))

def load_motion(path):
    with path.open("rb") as f:
        header=struct.unpack("<21d",f.read(168))
        assert header[0]==3065103 and header[3]==.2 and header[10:13]==(0.,0.,0.)
        meshes=[]
        for _ in range(2):
            n,=struct.unpack("<d",f.read(8))
            assert n==28928
            raw=struct.unpack("<"+"d"*int(n*9),f.read(int(n*9*8)))
            meshes.append(raw)
    def motion(pair):
        assert len(pair)==2 and all(isinstance(x,int) and 0<=x<28928 for x in pair)
        return dict(a=[meshes[0][pair[0]*9+j:pair[0]*9+j+3] for j in (0,3,6)],
                    b=[meshes[1][pair[1]*9+j:pair[1]*9+j+3] for j in (0,3,6)],
                    offset=header[4:7],velocity=header[7:10],wa=header[13:16],wb=header[16:19])
    return motion

def main(executable):
    p=Path("ci-results/physical-preview")
    d=Path(os.environ["APEX_TEMPORAL_EXPORT_DIR"])
    files=sorted(d.glob("*.bin"))
    expected={(w,i) for w,n in (("dry",19),("wet",18)) for i in range(1,n+1)}
    assert {f.name for f in files}=={f"{w}_{i:02d}.bin" for w,i in expected}
    assert {f.name for f in d.glob("*.groups")}=={f.name+".groups" for f in files}
    for f in files:assert Path(str(f)+".groups").stat().st_size==201*8
    with (p/"temporal-component.log").open("w") as log:
        proc=subprocess.run([executable,*map(str,files)],stdout=log,stderr=subprocess.STDOUT,timeout=180)
    text=(p/"temporal-component.log").read_text()
    print(text,end="")
    proc.check_returncode()
    def rows(marker):return [json.loads(x.split(" ",1)[1]) for x in text.splitlines() if x.startswith(marker+" ")]
    candidate=rows("APEX_NATIVE_TEMPORAL_CASE")
    meta=rows("APEX_TEMPORAL_COMPONENT_META")
    assert rows("APEX_TEMPORAL_COMPONENT_FIXTURES")==[dict(valid=4,invalid=5)]
    flat=json.loads((p/"temporal-native-result.json").read_text())["rows"]
    def key(x):return x["weather"],x["index"]
    assert len(candidate)==len(meta)==len(flat)==37 and set(map(key,candidate))==set(map(key,meta))==set(map(key,flat))==expected
    by_flat={key(x):x for x in flat}
    by_meta={key(x):x for x in meta}
    assert sum(x["reused"] for x in meta)==36
    certificates=[];corpus=[];same_witness=0;exact_upper=0;max_delta=0;max_width=0
    for x in candidate:
        w,i=key(x);r=by_flat[(w,i)]
        assert x["status"]==r["status"]=="CONTACT_BRACKET"
        assert 0<=x["lower_s"]<=x["upper_s"]<=.2 and x["upper_s"]-x["lower_s"]<2e-6
        # Both first-contact enclosures must overlap, not merely be near.
        assert x["lower_s"]<=r["upper_s"] and r["lower_s"]<=x["upper_s"],(w,i,"disjoint brackets",x,r)
        assert abs(x["upper_s"]-r["upper_s"])<2e-6
        assert x["total"]==r["total"]==836829184 and x["excluded"]+x["tested"]==x["total"]
        assert x["separated"]+x["unresolved"]+x["witnesses"]==x["tested"]
        assert x["tested"]+x["seed_checks"]<=100000 and x["node_visits"]<=2000000
        assert x["unresolved"]==0 and x["legacy_unresolved"]==x["refined_separated"]==len(x["uncertain_pairs"])
        assert x["seed_checks"]==r["seed_checks"] and x["seed_valid"]==r["seed_valid"]
        assert math.isfinite(x["witness_gap"]) and x["witness_gap"]<=0
        path=d/f"{w}_{i:02d}.bin";motion=load_motion(path)
        assert independent(motion(x["witness_pair"]),x["upper_s"]),(w,i,"independent witness failed")
        for u in x["uncertain_pairs"]:
            assert u["applied"] and not u["degenerate"] and u["begin_s"]<=u["lower_s"]<=u["upper_s"]<=u["end_s"]
            proof=certify(motion(u["pair"]),0,u["end_s"])
            assert proof["status"]=="CERTIFIED_SEPARATED",(w,i,u,proof)
            certificates.append(dict(weather=w,index=i,pair=u["pair"],end_s=u["end_s"],**proof))
        g=Path(str(path)+".groups")
        corpus.append(dict(weather=w,index=i,groups_sha256=hashlib.sha256(g.read_bytes()).hexdigest()))
        x["topology_us"]=by_meta[(w,i)]["topology_us"]
        same_witness+=x["witness_pair"]==r["witness_pair"];exact_upper+=x["upper_s"]==r["upper_s"]
        max_delta=max(max_delta,abs(x["upper_s"]-r["upper_s"]));max_width=max(max_width,x["upper_s"]-x["lower_s"])
    fields=("total","excluded","tested","unresolved","legacy_unresolved","refined_separated","refinement_nodes","witnesses","seed_checks","degenerate_tested","build_us","query_us","topology_us")
    totals={k:sum(x[k] for x in candidate) for k in fields}
    assert totals["total"]==30962679808 and totals["excluded"]+totals["tested"]==totals["total"]
    report=dict(status="PASS",cases=37,brackets_matched=37,independent_witnesses=37,refits=36,
                same_witness=same_witness,exact_upper=exact_upper,max_upper_delta_s=max_delta,max_width_s=max_width,
                certified_refinements=len(certificates),totals=totals,flat_build_us=sum(x["build_us"] for x in flat),
                flat_query_us=sum(x["query_us"] for x in flat))
    (p/"temporal-component-result.json").write_text(json.dumps(dict(**report,rows=candidate,certificates=certificates,corpus=corpus),indent=2)+"\n")
    print("APEX_TEMPORAL_COMPONENT_PARITY "+json.dumps(report))

if __name__=="__main__":main(sys.argv[1])
