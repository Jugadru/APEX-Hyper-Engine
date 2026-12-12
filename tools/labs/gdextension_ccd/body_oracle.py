"""Independent rational interval matrix reference for composed body motion.

The source is the authored Godot hierarchy. The enclosure covers all
combinations in a rectangular parameter domain, not only the sampled path.
It does not certify the actual single-precision runtime between samples.
"""
from fractions import Fraction as F
from functools import lru_cache
import json, math, os, struct
from pathlib import Path

G=F(1e-7)
EPS=F(1,math.factorial(21))
def point(x): return (F(x),F(x))
def add(a,b):return a[0]+b[0],a[1]+b[1]
def neg(a):return -a[1],-a[0]
def mul(a,b):
    p=[x*y for x in a for y in b]
    return min(p),max(p)
def isum(xs):
    a=point(0)
    for x in xs:a=add(a,x)
    return a
@lru_cache(None)
def trig(x,sine):
    x=F(x)
    start=int(sine)
    val=sum(((-1)**i*x**(2*i+start)/math.factorial(2*i+start) for i in range(11)),F(0))
    return val-EPS,val+EPS
@lru_cache(None)
def rotation(a,b,axis):
    assert -1<=a<=b<=1
    sa,sb=trig(a,True),trig(b,True)
    ca,cb=trig(a,False),trig(b,False)
    s=(sa[0],sb[1])
    c=(min(ca[0],cb[0]),F(1) if a<=0<=b else max(ca[1],cb[1]))
    z,o=point(0),point(1)
    return ((o,z,z),(z,c,neg(s)),(z,s,c)) if axis=="x" else ((c,neg(s),z),(s,c,z),(z,z,o))
def matvec(m,p):return [isum(mul(a,b) for a,b in zip(row,p)) for row in m]
def directed(x,lower):
    y=float(x)
    return math.nextafter(y,-math.inf if lower else math.inf) if (F(y)>x if lower else F(y)<x) else y
def ref(tri,m,h,ranges):
    pitch,roll,drs,heave=ranges
    R=[rotation(*drs,"x"),rotation(*roll,"z"),rotation(*pitch,"x")]
    root=[[point(m[3*j+k]) for j in range(3)] for k in range(3)]
    lo=[None]*3;hi=[None]*3
    for i in range(0,9,3):
        p=matvec(R[0],list(map(point,tri[i:i+3])))
        p=[add(x,point(y)) for x,y in zip(p,h)]
        p=matvec(R[2],matvec(R[1],p))
        p[1]=add(p[1],tuple(map(F,heave)))
        p=[add(x,point(y)) for x,y in zip(matvec(root,p),m[9:12])]
        for k,(a,b) in enumerate(p):
            lo[k]=a if lo[k] is None else min(a,lo[k])
            hi[k]=b if hi[k] is None else max(b,hi[k])
    return [directed(x-G,True) for x in lo]+[directed(x+G,False) for x in hi]
def sample(p,m,h,pitch,roll,drs,heave):
    # Independent scalar rotation evaluation for source sample parity.
    x,y,z=p
    c,s=math.cos(drs),math.sin(drs)
    x,y,z=x+h[0],c*y-s*z+h[1],s*y+c*z+h[2]
    c,s=math.cos(roll),math.sin(roll)
    x,y=c*x-s*y,s*x+c*y
    c,s=math.cos(pitch),math.sin(pitch)
    y,z=c*y-s*z+heave,s*y+c*z
    return [math.fsum(m[3*j+k]*v for j,v in enumerate((x,y,z)))+m[9+k] for k in range(3)]
def main():
    obj=json.loads(Path(os.environ["APEX_JOINT_EXPORT"]).read_text())
    dest=Path(os.environ["APEX_BODY_FIXTURE"])
    dest.mkdir(parents=True,exist_ok=True)
    samples=obj["body_samples"]
    assert [s["u"] for s in samples]==[0.,.25,.5,.75,1.]
    m=[float(x) for v in obj["states"][0]["model"] for x in v]
    hinge=obj["drs_hinge"]
    # Bounds include actual source angle/heave encodings as well as nominal
    # controlled endpoints. No inferred interpolation of Godot float state.
    pitch=(min(-.014,*(s["angles"][0] for s in samples)),max(0.,*(s["angles"][0] for s in samples)))
    roll=(min(0.,*(s["angles"][1] for s in samples)),max(.018,*(s["angles"][1] for s in samples)))
    drs=(min(-.48,*(s["angles"][2] for s in samples)),max(0.,*(s["angles"][2] for s in samples)))
    heave=(min(0.,*(s["heave"] for s in samples)),max(.012*.60/.54,*(s["heave"] for s in samples)))
    indexed=[{r["part"]:r["world"] for r in st["parts"]} for st in samples]
    coords=[];rows=[];expected=[]
    original=0;checked=0;max_error=0.;counts={}
    for i,part in enumerate(obj["parts"]):
        if part["kind"] not in ("chassis","drs"):continue
        kind=part["kind"]
        counts[kind]=counts.get(kind,0)+1
        h=hinge if kind=="drs" else [0.,0.,0.]
        ranges=[pitch,roll,drs if kind=="drs" else (0.,0.),heave]
        loc=part["body_local"]
        assert len(loc)==part["faces"]*9
        assert all(len(st[i])==len(loc) for st in indexed)
        for j in range(0,len(loc),9):
            tri=loc[j:j+9];idx=len(coords)//9;coords.extend(tri)
            box=ref(tri,m,h,ranges)
            rows.extend([idx]+m+h+[x for pair in ranges for x in pair]);expected.extend(box);original+=1
            for st,world in zip(samples,indexed):
                p,r,d=st["angles"]
                for k in range(0,9,3):
                    ideal=sample(tri[k:k+3],m,h,p,r,d if kind=="drs" else 0.,st["heave"])
                    actual=world[i][j+k:j+k+3]
                    e=math.dist(ideal,actual)
                    max_error=max(max_error,e)
                    assert e<=2e-6,(part["path"],j,st["u"],e)
                    assert all(box[q]-2e-6<=actual[q]<=box[q+3]+2e-6 for q in range(3))
                    checked+=1
    link_faces=sum(p["faces"] for p in obj["parts"] if p["kind"]=="link")
    assert counts=={"chassis":41,"drs":1} and original+10208+link_faces==28928
    assert checked==original*15
    I=[1.,0.,0.,0.,1.,0.,0.,0.,1.,0.,0.,0.]
    T=[0.,1.,0.,0.,0.,1.,0.,-1.,0.]
    cases=[
        (T,I,[0.,0.,0.],[(-1.,1.),(-1.,1.),(-1.,1.),(-.1,.1)]),
        (T,I,[1.,2.,3.],[(0.,0.)]*4),
        (T,[1.,.3,0.,.1,2.,.5,0.,-.4,.7,1.,2.,3.],[.3,.2,-.1],[(.2,.9),(-.9,-.2),(-.5,.5),(.1,.2)]),
        ([5e-324,0.,0.,0.,-5e-324,0.,0.,0.,5e-324],I,[0.,0.,0.],[(-1.,1.)]*3+[(0.,0.)])
    ]
    for tri,root,h,ranges in cases:
        idx=len(coords)//9;coords.extend(tri);rows.extend([idx]+root+h+[x for pair in ranges for x in pair]);expected.extend(ref(tri,root,h,ranges))
    n=original+len(cases)
    assert len(rows)==24*n and len(coords)==9*n and len(expected)==6*n
    for name,data in (("geometry.bin",coords),("rows.bin",rows),("expected.bin",expected)):
        (dest/name).write_bytes(struct.pack(f"<{len(data)}d",*data))
    report=dict(status="PASS",original_rows=original,link_faces_excluded=link_faces,adversarial_rows=4,rows=n,fields=6*n,parts=42,states=5,sampled_vertices=checked,max_sample_error=max_error,scope="fixed affine root, independently bounded pitch roll DRS heave")
    (dest/"oracle.json").write_text(json.dumps(report,indent=2)+"\n")
    print("APEX_BODY_ORACLE "+json.dumps(report))
if __name__=="__main__":main()
