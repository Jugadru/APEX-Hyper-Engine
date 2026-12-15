"""Exact rational endpoint oracle for affine-linear swept boxes.
Inputs are exact rational interpretations of their binary64 encodings.
No native geometry implementation is imported.
"""
from fractions import Fraction as F
import json, math, os, struct
from pathlib import Path

def flatten(t): return [float(x) for v in t for x in v]
def directed(x,lower):
    y=float(x)
    if (lower and F(y)>x) or (not lower and F(y)<x):
        y=math.nextafter(y,-math.inf if lower else math.inf)
    return y

def reference(tri,transforms):
    p=[list(map(F,tri[i:i+3])) for i in (0,3,6)]
    m=[list(map(F,t)) for t in transforms]
    endpoints=[[[t[9+k]+sum((t[3*j+k]*v[j] for j in range(3)),F(0)) for k in range(3)] for v in p] for t in m]
    g=F(1e-7)
    lo=[min(v[k] for e in endpoints for v in e)-g for k in range(3)]
    hi=[max(v[k] for e in endpoints for v in e)+g for k in range(3)]
    # Exact rational witness at interior time AND barycentric point.
    for u in (F(1,7),F(1,2),F(6,7)):
        for k in range(3):
            x=sum(((1-u)*endpoints[0][j][k]+u*endpoints[1][j][k])*w for j,w in enumerate((F(1,6),F(1,3),F(1,2))))
            assert lo[k]<=x<=hi[k]
    return [directed(x,True) for x in lo]+[directed(x,False) for x in hi]

def main():
    src=Path(os.environ["APEX_JOINT_EXPORT"])
    dest=Path(os.environ["APEX_AFFINE_FIXTURE"])
    o=json.loads(src.read_text())
    coords=[];rows=[];expected=[]
    for i,part in enumerate(o["parts"]):
        loc=part["local"]
        assert len(loc)==part["faces"]*9
        ts=[flatten(st["parts"][i]["transform"]) for st in o["states"]]
        for j in range(0,len(loc),9):
            tri=loc[j:j+9];idx=len(coords)//9;coords.extend(tri)
            for a,b in ((0,1),(1,2)):
                rows.extend([idx]+ts[a]+ts[b])
                expected.extend(reference(tri,[ts[a],ts[b]]))
    assert len(coords)==28928*9 and len(rows)==57856*25
    identity=[1.,0.,0.,0.,1.,0.,0.,0.,1.,0.,0.,0.]
    # Cancellation, tiny/subnormal, negative scaling, collapse, large but
    # admissible magnitudes and degenerate triangles.
    fixtures=[
        ([10000.,-10000.,1.,9999.,-9999.,0.,0.,0.,0.],
         identity,[1.,0.,0.,1.,1.,0.,0.,0.,1.,0.,0.,0.]),
        ([5e-324,0.,0.,0.,-5e-324,0.,0.,0.,5e-324],identity,[0.]*12),
        ([1.,2.,3.,1.,2.,3.,1.,2.,3.],identity,[-1.,0.,0.,0.,2.,0.,0.,0.,.5,3.,-4.,5.]),
        ([1.,0.,0.,0.,1.,0.,0.,0.,1.],identity,[0.,0.,0.,0.,0.,0.,0.,0.,0.,10000.,-10000.,1.])
    ]
    for tri,a,b in fixtures:
        idx=len(coords)//9;coords.extend(tri);rows.extend([idx]+a+b);expected.extend(reference(tri,[a,b]))
    assert len(rows)//25==57860
    def write(name,arr):
        (dest/name).write_bytes(struct.pack(f"<{len(arr)}d",*arr))
    dest.mkdir(parents=True,exist_ok=True)
    write("geometry.bin",coords);write("rows.bin",rows);write("expected.bin",expected)
    print("APEX_AFFINE_ORACLE "+json.dumps(dict(status="PASS",original_rows=57856,adversarial_rows=4,rows=57860,fields=347160,exact_interior_checks=520740)))
if __name__=="__main__":main()
