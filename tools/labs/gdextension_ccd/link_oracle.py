"""Independent exact-rational anchored link envelope and source pose parity.

The ideal link has an axial coordinate 1/2+y/h and an arbitrary rotated
radial offset. The rational envelope uses an L1 upper bound on its radius
and on each root row norm. Samples independently reconstruct the shortest
rotation used by the original Godot telescoping visual linkage.
"""
from fractions import Fraction as F
import json, math, os, struct
from pathlib import Path
from body_oracle import point, add, neg, mul, matvec, rotation, directed, G

def ref(tri,m,a,b,h,ranges):
    pitch,roll,heave=ranges
    A=matvec(rotation(*pitch,"x"),matvec(rotation(*roll,"z"),list(map(point,a))))
    A[1]=add(A[1],tuple(map(F,heave)))
    B=list(map(point,b))
    delta=[add(x,neg(y)) for x,y in zip(B,A)]
    assert any(x[0]>F(.001) or x[1]<-F(.001) for x in delta),"uncertified noncollapse"
    root=[[point(m[3*j+k]) for j in range(3)] for k in range(3)]
    norms=[sum(abs(F(m[3*j+k])) for j in range(3)) for k in range(3)]
    lo=[None]*3;hi=[None]*3
    for j in range(0,9,3):
        x,y,z=map(F,tri[j:j+3])
        lam=F(1,2)+y/F(h)
        center=[add(mul(point(1-lam),a),mul(point(lam),b)) for a,b in zip(A,B)]
        radius=abs(x)+abs(z)
        for k,(l,u) in enumerate(matvec(root,center)):
            pad=radius*norms[k]
            l+=F(m[9+k])-pad
            u+=F(m[9+k])+pad
            lo[k]=l if lo[k] is None else min(lo[k],l)
            hi[k]=u if hi[k] is None else max(hi[k],u)
    return [directed(x-G,True) for x in lo]+[directed(x+G,False) for x in hi]

def cross(a,b):
    return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
def dot(a,b):return math.fsum(x*y for x,y in zip(a,b))
def rotate(p,pitch,roll):
    x,y,z=p
    c,s=math.cos(roll),math.sin(roll)
    x,y=c*x-s*y,s*x+c*y
    c,s=math.cos(pitch),math.sin(pitch)
    return (x,c*y-s*z,s*y+c*z)
def world(p,m):
    return [math.fsum(m[3*j+k]*p[j] for j in range(3))+m[9+k] for k in range(3)]
def setup(a,b,pitch,roll,heave):
    A=list(rotate(a,pitch,roll));A[1]+=heave
    d=[y-x for x,y in zip(A,b)]
    length=math.hypot(*d)
    assert length>.001
    u=rotate((0.,1.,0.),pitch,roll)
    v=[x/length for x in d]
    w=cross(u,v);den=1+dot(u,v)
    assert den>.001
    return A,w,den
def sample(p,m,b,h,pitch,roll,A,w,den):
    x,y,z=p
    lam=.5+y/h
    radial=rotate((x,0.,z),pitch,roll)
    t=cross(w,radial);t2=cross(w,t)
    q=[(1-lam)*A[k]+lam*b[k]+radial[k]+t[k]+t2[k]/den for k in range(3)]
    return world(q,m)

def main():
    obj=json.loads(Path(os.environ["APEX_JOINT_EXPORT"]).read_text())
    dest=Path(os.environ["APEX_LINK_FIXTURE"])
    dest.mkdir(parents=True,exist_ok=True)
    samples=obj["body_samples"]
    assert [s["u"] for s in samples]==[0.,.25,.5,.75,1.]
    m=[float(x) for v in obj["states"][0]["model"] for x in v]
    pitch=(min(-.014,*(s["angles"][0] for s in samples)),max(0.,*(s["angles"][0] for s in samples)))
    roll=(min(0.,*(s["angles"][1] for s in samples)),max(.018,*(s["angles"][1] for s in samples)))
    heave=(min(0.,*(s["heave"] for s in samples)),max(.012*.60/.54,*(s["heave"] for s in samples)))
    ranges=[pitch,roll,heave]
    indexed=[{r["part"]:r for r in st["parts"]} for st in samples]
    coords=[];rows=[];expected=[]
    original=checked=anchors=0;max_error=max_anchor=0.;ids=[]
    for i,part in enumerate(obj["parts"]):
        if part["kind"]!="link":continue
        ids.append(part["index"])
        a,b,h=part["inner"],part["outer"],part["height"]
        loc=part["local"]
        assert len(loc)==part["faces"]*9 and part["faces"]==72
        assert all(len(st[i]["world"])==len(loc) for st in indexed)
        poses=[]
        for st,source in zip(samples,indexed):
            p,r,_=st["angles"]
            A,w,den=setup(a,b,p,r,st["heave"])
            for key,target in (("inner",A),("outer",b)):
                e=math.dist(world(target,m),source[i][key])
                max_anchor=max(max_anchor,e)
                assert e<=2e-6,(i,key,e)
                anchors+=1
            poses.append((p,r,A,w,den))
        for j in range(0,len(loc),9):
            tri=loc[j:j+9];idx=len(coords)//9;coords.extend(tri)
            box=ref(tri,m,a,b,h,ranges)
            rows.extend([idx]+m+a+b+[h]+[x for pair in ranges for x in pair])
            expected.extend(box);original+=1
            for source,pose in zip(indexed,poses):
                p,r,A,w,den=pose
                for k in range(0,9,3):
                    ideal=sample(tri[k:k+3],m,b,h,p,r,A,w,den)
                    actual=source[i]["world"][j+k:j+k+3]
                    e=math.dist(ideal,actual)
                    max_error=max(max_error,e)
                    assert e<=2e-6,(i,j,e)
                    assert all(box[q]-2e-6<=actual[q]<=box[q+3]+2e-6 for q in range(3))
                    checked+=1
    assert sorted(ids)==list(range(8)) and original==576 and checked==8640 and anchors==80
    I=[1.,0.,0.,0.,1.,0.,0.,0.,1.,0.,0.,0.]
    T=[.1,-.5,0.,0.,.5,.1,-.1,0.,0.]
    cases=[
        (T,I,[0.,0.,0.],[2.,0.,0.],1.,[(0.,0.)]*3),
        (T,[1.,.3,0.,.1,2.,.5,0.,-.4,.7,1.,2.,3.],[.2,.1,-.1],[3.,0.,0.],1.,[(-.2,.2),(-.3,.1),(-.1,.1)]),
        ([0.,-.75,0.,0.,.75,0.,0.,0.,0.],I,[0.,0.,0.],[-2.,0.,0.],1.,[(-1.,1.),(-1.,1.),(0.,.1)]),
        ([5e-324,0.,0.]*3,I,[0.,0.,0.],[0.,2.,0.],1.,[(0.,0.)]*3)
    ]
    for tri,root,a,b,h,ranges in cases:
        idx=len(coords)//9;coords.extend(tri)
        rows.extend([idx]+root+a+b+[h]+[x for pair in ranges for x in pair])
        expected.extend(ref(tri,root,a,b,h,ranges))
    n=580
    assert len(rows)==26*n and len(coords)==9*n and len(expected)==6*n
    for name,data in (("geometry.bin",coords),("rows.bin",rows),("expected.bin",expected)):
        (dest/name).write_bytes(struct.pack(f"<{len(data)}d",*data))
    report=dict(status="PASS",original_rows=original,adversarial_rows=4,rows=n,fields=6*n,links=8,states=5,sampled_vertices=checked,anchor_checks=anchors,max_sample_error=max_error,max_anchor_error=max_anchor,scope="fixed affine root, anchored telescoping link, arbitrary radial twist envelope")
    print("APEX_LINK_ORACLE "+json.dumps(report))
if __name__=="__main__":main()
