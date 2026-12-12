"""Independent exact extrema of quadratic affine trajectories.
Controls are experimental, not reconstructed actual joint paths.
For each vertex coordinate q(u)=a+2(b-a)u+(a-2b+c)u^2,
evaluate endpoints and any stationary point using exact fractions.
After depth d, the control-hull slack is bounded by
abs(a-2*b+c)/(4*4**d), using the midpoint of each subinterval.
"""
from fractions import Fraction as F
import json, math, os, struct
from pathlib import Path

DEPTH=4
GUARD=F(1e-7)

def directed(x,lower):
    y=float(x)
    if (lower and F(y)>x) or (not lower and F(y)<x):
        y=math.nextafter(y,-math.inf if lower else math.inf)
    return y

def flatten(t):return [float(x) for v in t for x in v]

def exact(tri,matrices):
    points=[list(map(F,tri[i:i+3])) for i in (0,3,6)]
    ms=[list(map(F,m)) for m in matrices]
    lo=[None]*3;hi=[None]*3;slack=[F(0)]*3;interior=0
    for p in points:
        for k in range(3):
            a,b,c=[m[9+k]+sum((m[3*j+k]*p[j] for j in range(3)),F(0)) for m in ms]
            d=a-2*b+c
            extrema=[a,c]
            if d:
                u=(a-b)/d
                if 0<u<1:
                    extrema.append(a+2*(b-a)*u+d*u*u)
                    interior+=1
            x,y=min(extrema),max(extrema)
            lo[k]=x if lo[k] is None else min(lo[k],x)
            hi[k]=y if hi[k] is None else max(hi[k],y)
            slack[k]=max(slack[k],abs(d)/4)
    bounds=[directed(x-GUARD,True) for x in lo]+[directed(x+GUARD,False) for x in hi]
    return bounds,[directed(x,False) for x in slack],interior

def main():
    obj=json.loads(Path(os.environ["APEX_JOINT_EXPORT"]).read_text())
    dest=Path(os.environ["APEX_QUADRATIC_FIXTURE"])
    dest.mkdir(parents=True,exist_ok=True)
    coords=[];rows=[];refs=[];slacks=[];interior=0
    def append(idx,tri,a,b,c):
        nonlocal interior
        bound,slack,n=exact(tri,[a,b,c])
        rows.extend([idx]+a+b+c);refs.extend(bound);slacks.extend(slack)
        interior+=n
    for i,p in enumerate(obj["parts"]):
        ts=[flatten(st["parts"][i]["transform"]) for st in obj["states"]]
        loc=p["local"]
        assert len(loc)==9*p["faces"]
        for j in range(0,len(loc),9):
            tri=loc[j:j+9];idx=len(coords)//9;coords.extend(tri)
            for l,h in ((0,1),(1,2)):
                a,c=ts[l],ts[h]
                b=[(x+y)*0.5 for x,y in zip(a,c)]
                # Deliberate nonlinear perturbations, same for all faces of a component.
                b[9]+=0.01*((i%5)-2)
                b[10]+=0.02
                b[3]+=0.015*((i%3)-1)
                append(idx,tri,a,b,c)
    assert len(coords)==28928*9 and len(rows)==57856*37
    I=[1.,0.,0.,0.,1.,0.,0.,0.,1.,0.,0.,0.]
    def shifted(x,y,z):
        return I[:9]+[x,y,z]
    cases=[
        ([0.,0.,0.,1.,0.,0.,0.,1.,0.],I,shifted(0.,2.,0.),I),
        ([0.,0.,0.,1.,0.,0.,0.,1.,0.],I,shifted(0.,-3.,0.),shifted(0.,1.,0.)),
        ([10000.,-10000.,1.,9999.,-9999.,0.,0.,0.,0.],I,[1.,0.,0.,1.,1.,0.,0.,0.,1.,0.,0.,0.],I),
        ([5e-324,0.,0.,0.,-5e-324,0.,0.,0.,5e-324],I,[0.]*12,I),
        ([1.,2.,3.]*3,I,[-1.,0.,0.,0.,2.,0.,0.,0.,.5,3.,-4.,5.],I),
        ([0.,0.,0.,1.,0.,0.,0.,1.,0.],I,shifted(2.,0.,0.),shifted(1.,0.,0.))
    ]
    for tri,a,b,c in cases:
        idx=len(coords)//9;coords.extend(tri);append(idx,tri,a,b,c)
    assert len(rows)//37==57862 and interior>0
    for name,data in (("geometry.bin",coords),("rows.bin",rows),("expected.bin",refs),("slack.bin",slacks)):
        (dest/name).write_bytes(struct.pack(f"<{len(data)}d",*data))
    print("APEX_QUADRATIC_ORACLE "+json.dumps(dict(status="PASS",rows=57862,original_rows=57856,adversarial_rows=6,fields=347172,scalar_polynomials=520758,interior_extrema=interior,depth=DEPTH)))
if __name__=="__main__":main()
