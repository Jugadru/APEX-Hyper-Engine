"""Rational continuous interval reference for actual nominal wheel geometry.

Independent direct Taylor sums, not the native interval recurrence.
The ideal trajectory is fixed mount * local X rotation. Godot's sampled
single-precision transforms are checked separately against the ideal path.
"""
from fractions import Fraction as F
from functools import lru_cache
import json, math, os, struct
from pathlib import Path
G=F(1e-7)
EPS=F(1, math.factorial(21))

@lru_cache(None)
def trig(x,sine):
    x=F(x)
    start=1 if sine else 0
    val=sum(((-1)**i*x**(2*i+start)/math.factorial(2*i+start) for i in range(11)),F(0))
    return val-EPS,val+EPS

def mul(x,a):
    return min(x*a[0],x*a[1]),max(x*a[0],x*a[1])

def coeff(p,m,k):
    return m[9+k]+m[k]*p[0],m[3+k]*p[1]+m[6+k]*p[2],m[6+k]*p[1]-m[3+k]*p[2]

def directed(x,lower):
    y=float(x)
    return math.nextafter(y,-math.inf if lower else math.inf) if (F(y)>x if lower else F(y)<x) else y

def ref(tri,m,a,b):
    m=list(map(F,m))
    sa,sb=trig(a,True),trig(b,True)
    ca,cb=trig(a,False),trig(b,False)
    sn=(sa[0],sb[1])
    cs=(min(ca[0],cb[0]),F(1) if a<=0<=b else max(ca[1],cb[1]))
    lo=[None]*3;hi=[None]*3
    for j in range(0,9,3):
        p=list(map(F,tri[j:j+3]))
        for k in range(3):
            base,c,s=coeff(p,m,k)
            cl,ch=mul(c,cs);sl,sh=mul(s,sn)
            l,h=base+cl+sl-G,base+ch+sh+G
            lo[k]=l if lo[k] is None else min(l,lo[k])
            hi[k]=h if hi[k] is None else max(h,hi[k])
    return [directed(x,True) for x in lo]+[directed(x,False) for x in hi]

def sample(p,m,a):
    c,s=math.cos(a),math.sin(a)
    q=(p[0],c*p[1]-s*p[2],s*p[1]+c*p[2])
    return [math.fsum(m[j*3+k]*q[j] for j in range(3))+m[9+k] for k in range(3)]

def main():
    obj=json.loads(Path(os.environ["APEX_JOINT_EXPORT"]).read_text())
    dest=Path(os.environ["APEX_WHEEL_FIXTURE"])
    dest.mkdir(parents=True,exist_ok=True)
    samples=obj["wheel_samples"]
    assert [s["distance_mm"] for s in samples]==[0.,46.25,92.5,138.75,185.]
    end=-obj["distance_mm"]/1000/obj["wheel_radius"]
    assert abs(end+.5)<1e-15
    coords=[];rows=[];expected=[]
    max_sample_error=0.;checked=0;original=0;parts=0
    indexed=[{r["part"]:r["world"] for r in st["parts"]} for st in samples]
    for i,part in enumerate(obj["parts"]):
        if part["kind"]!="wheel":continue
        parts+=1
        m=[float(x) for v in obj["states"][0]["wheels"][part["index"]]["mount"] for x in v]
        loc=part["spin_local"]
        assert len(loc)==part["faces"]*9
        assert all(len(st[i])==len(loc) for st in indexed)
        for j in range(0,len(loc),9):
            tri=loc[j:j+9];idx=len(coords)//9;coords.extend(tri)
            box=ref(tri,m,end,0.)
            rows.extend([idx]+m+[end,0.]);expected.extend(box);original+=1
            for st,world in zip(samples,indexed):
                a=-st["distance_mm"]/1000/obj["wheel_radius"]
                for k in range(0,9,3):
                    ideal=sample(tri[k:k+3],m,a)
                    actual=world[i][j+k:j+k+3]
                    e=math.dist(ideal,actual)
                    max_sample_error=max(max_sample_error,e)
                    assert e<=2e-6,(i,j,a,e)
                    assert all(box[q]-2e-6<=actual[q]<=box[q+3]+2e-6 for q in range(3))
                    checked+=1
    assert parts==48 and original==10208 and checked==153120
    I=[1.,0.,0.,0.,1.,0.,0.,0.,1.,0.,0.,0.]
    T=[0.,1.,0.,0.,0.,1.,0.,-1.,0.]
    cases=[(T,I,-1.,1.),(T,I,0.,0.),(T,I,.2,.9),(T,I,-.9,-.2),
           (T,[1.,.3,0.,.1,2.,.5,0.,-.4,.7,1.,2.,3.],-1.,1.),
           ([5e-324,0.,0.,0.,-5e-324,0.,0.,0.,5e-324],I,-1.,1.)]
    for tri,m,a,b in cases:
        idx=len(coords)//9;coords.extend(tri);rows.extend([idx]+m+[a,b]);expected.extend(ref(tri,m,a,b))
    assert len(rows)//15==10214
    for name,data in (("geometry.bin",coords),("rows.bin",rows),("expected.bin",expected)):
        (dest/name).write_bytes(struct.pack(f"<{len(data)}d",*data))
    print("APEX_WHEEL_ORACLE "+json.dumps(dict(status="PASS",original_rows=original,adversarial_rows=6,rows=10214,fields=61284,parts=parts,axes=4,sampled_vertices=checked,max_sample_error=max_sample_error,scope="fixed mount nominal local X roll")))
if __name__=="__main__":main()
