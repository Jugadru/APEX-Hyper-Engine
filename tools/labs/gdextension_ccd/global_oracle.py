"""GEO-06A independent rational outer envelope and spatial hash.
Global translation is a quadratic Bezier path; control hull is conservative.
Yaw is independently bounded. References start from rational local envelopes
rounded outward to binary64, not from native mixed cache output.
"""
from fractions import Fraction as F
import json,math,os
from pathlib import Path
from body_oracle import trig, directed, G
from mixed_oracle import read, write, pairs, FACES

def multiply(a,b):
    v=[x*y for x in a for y in b]
    return min(v),max(v)
def ref(box,m):
    a,b=m[:2]
    sa,sb=trig(a,True),trig(b,True)
    ca,cb=trig(a,False),trig(b,False)
    sn=(sa[0],sb[1])
    cs=(min(ca[0],cb[0]),F(1) if a<=0<=b else max(ca[1],cb[1]))
    x,y,z=[(F(box[k]),F(box[k+3])) for k in range(3)]
    xc,zs,xs,zc=multiply(x,cs),multiply(z,sn),multiply(x,sn),multiply(z,cs)
    q=[(xc[0]+zs[0],xc[1]+zs[1]),y,(zc[0]-xs[1],zc[1]-xs[0])]
    lo=[];hi=[]
    for k,(l,h) in enumerate(q):
        v=[F(m[2+k+3*j]) for j in range(3)]
        lo.append(directed(l+min(v)-G,True))
        hi.append(directed(h+max(v)+G,False))
    return tuple(lo+hi)

def motion(yaw,a,b,c):
    return list(yaw)+list(a)+list(b)+list(c)

def main():
    src=Path(os.environ["APEX_MIXED_FIXTURE"])
    dst=Path(os.environ["APEX_GLOBAL_FIXTURE"])
    dst.mkdir(parents=True,exist_ok=True)
    flat=read(src/"local-bounds.bin")
    assert len(flat)==FACES*6
    local=[flat[i:i+6] for i in range(0,len(flat),6)]
    still=motion((0.,0.),(0.,0.,0.),(0.,0.,0.),(0.,0.,0.))
    moving=motion((-.002,.002),(0.,0.,0.),(.001,0.,.003),(0.,0.,.001))
    cases=[
        ("separated",still,motion((-.01,.01),(4.,0.,0.),(4.125,0.,.01),(4.,0.,0.))),
        ("lateral",still,motion((-.004,.006),(.875,0.,.125),(.865,0.,.13),(.875,0.,.125))),
        ("rear",moving,motion((-.005,.005),(0.,0.,2.),(.002,0.,1.99),(0.,0.,2.)))
    ]
    data=[3065108,FACES,len(cases)]
    reports=[]
    for name,a,b in cases:
        aa=[ref(x,a) for x in local]
        bb=[ref(x,b) for x in local]
        expected=pairs(aa,bb)
        assert (len(expected)==0)==(name=="separated"),(name,len(expected))
        data.extend(a+b+[len(expected)])
        data.extend(x for box in aa+bb for x in box)
        data.extend(x for pair in expected for x in pair)
        reports.append(dict(name=name,pairs=len(expected),fields=2*FACES*6))
        print("APEX_GLOBAL_ORACLE_CASE "+json.dumps(reports[-1]),flush=True)
    # Interior Bezier excursion must be included although endpoints coincide.
    q=motion((0.,0.),(0.,0.,0.),(2.,0.,0.),(0.,0.,0.))
    box=ref((0.,0.,0.,0.,0.,0.),q)
    assert box[3]>=1. and box[0]<=0.
    write(dst/"global.bin",data)
    report=dict(status="PASS",cases=3,triangles=2*FACES,components=196,fields=3*2*FACES*6,pairs=sum(x["pairs"] for x in reports),interior_excursion=True,reports=reports)
    (dst/"oracle.json").write_text(json.dumps(report,indent=2)+"\n")
    print("APEX_GLOBAL_ORACLE "+json.dumps(report),flush=True)
if __name__=="__main__":main()
