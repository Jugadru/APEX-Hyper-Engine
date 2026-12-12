"""GEO-05A: independent spatial-hash oracle for controlled component motion.

Uses every triangle from dry_01 and wet_01 original mesh exports. Centers
are controlled AABB pivots, not actual suspension joint metadata. Quaternion
rotation is independent of native Rodrigues implementation. Sampling checks
containment, not a proof of continuous contact. Candidate equality is against
the specified conservative swept-box envelope, not physical TOI.
"""
import hashlib
import itertools
import json
import math
import os
import struct
from pathlib import Path

FACES=28928
GROUPS=98
GUARD=1e-7
CELL=0.25
SAMPLES=9

def load(path):
    raw=path.read_bytes()
    assert len(raw)%8==0
    d=struct.unpack(f"<{len(raw)//8}d",raw)
    assert d[0]==3065102 and 0<=d[3]<=0.0001
    pos=19
    sides=[]
    for _ in range(2):
        assert d[pos:pos+4]==(98,28928,18988,288)
        counts=d[pos+4:pos+102]
        assert all(n>0 and int(n)==n for n in counts) and sum(counts)==FACES
        pos+=102
        coords=d[pos:pos+9*FACES]
        pos+=15*FACES
        assert all(math.isfinite(x) for x in coords)
        groups=[]
        offset=0
        for n in map(int,counts):
            ts=[tuple(tuple(coords[9*i+3*j:9*i+3*j+3]) for j in range(3)) for i in range(offset,offset+n)]
            points=[v for t in ts for v in t]
            pivot=tuple((min(p[k] for p in points)+max(p[k] for p in points))/2 for k in range(3))
            local=[tuple(tuple(v[k]-pivot[k] for k in range(3)) for v in t) for t in ts]
            for t,u in zip(ts,local):
                for v,q in zip(t,u):
                    assert all(abs(q[k]+pivot[k]-v[k])<=2e-12 for k in range(3))
            groups.append((pivot,local))
            offset+=n
        sides.append(groups)
    assert pos<len(d) and len(d)==pos+1+2*int(d[pos])
    return raw,sides,d[4:7]

def quaternion_matrix(w,t):
    speed=math.hypot(*w)
    if speed==0 or t==0:
        return ((1.,0.,0.),(0.,1.,0.),(0.,0.,1.))
    half=speed*t/2
    q=math.sin(half)/speed
    x,y,z=(v*q for v in w)
    s=math.cos(half)
    return ((1-2*(y*y+z*z),2*(x*y-s*z),2*(x*z+s*y)),
            (2*(x*y+s*z),1-2*(x*x+z*z),2*(y*z-s*x)),
            (2*(x*z-s*y),2*(y*z+s*x),1-2*(x*x+y*y)))

def pose_transform(m,t):
    o,v,a,w=m[:3],m[3:6],m[6:9],m[9:12]
    return quaternion_matrix(w,t),tuple(o[k]+v[k]*t+0.5*a[k]*t*t for k in range(3))

def transform(p,mt):
    r,c=mt
    return tuple(math.fsum(r[k][j]*p[j] for j in range(3))+c[k] for k in range(3))

def boxes(groups,motions,check_samples):
    result=[]
    checked=0
    for (_,tris),m in zip(groups,motions):
        d=m[12]
        h=d/2
        mid=pose_transform(m,h)
        speed=math.hypot(*m[9:12])
        linear=[max(abs(m[3+k]),abs(m[3+k]+m[6+k]*d))*h+GUARD for k in range(3)]
        sample_transforms=[pose_transform(m,d*i/(SAMPLES-1)) for i in range(SAMPLES)] if check_samples else []
        for tri in tris:
            r=max(math.hypot(*p) for p in tri)
            xyz=[transform(p,mid) for p in tri]
            pad=[r*speed*h+x for x in linear]
            box=tuple(min(p[k] for p in xyz)-pad[k] for k in range(3))+tuple(max(p[k] for p in xyz)+pad[k] for k in range(3))
            for mt in sample_transforms:
                for p in tri:
                    v=transform(p,mt)
                    assert all(box[k]-2e-12<=v[k]<=box[k+3]+2e-12 for k in range(3))
                    checked+=1
            result.append(box)
    return result,checked

def cells(b):
    lo=[math.floor((b[k]-GUARD)/CELL) for k in range(3)]
    hi=[math.floor((b[k+3]+GUARD)/CELL) for k in range(3)]
    assert math.prod(hi[k]-lo[k]+1 for k in range(3))<=4096
    return itertools.product(*(range(lo[k],hi[k]+1) for k in range(3)))

def overlaps(a,b):
    return all(a[k]-b[k+3]<=GUARD and b[k]-a[k+3]<=GUARD for k in range(3))

def pairs(a,b):
    grid={}
    for j,box in enumerate(b):
        for key in cells(box):
            grid.setdefault(key,[]).append(j)
    out=[]
    for i,box in enumerate(a):
        possible=set()
        for key in cells(box):
            possible.update(grid.get(key,()))
        out.extend((i,j+len(a)) for j in sorted(possible) if overlaps(box,b[j]))
    return out

def motion(side,groups,offset,state):
    rows=[]
    for i,(pivot,_) in enumerate(groups):
        o=[pivot[k]+(offset[k] if side else 0.) for k in range(3)]
        v=[.12*((i%5)-2),.04*((i%3)-1),.07*((i%7)-3)]
        a=[.3*((i%3)-1),.2*((i%5)-2),.1*((i%7)-3)]
        w=[.4*((i%7)-3),.3*((i%5)-2),.5*((i%3)-1)]
        if side:
            v[0]+=.15
            w[2]-=.2
        if state>=1 and i in (0,17,51,97):
            o[1]+=.015*(1+side)
            w[0]+=1.25
            a[2]-=.5
        if state>=2:
            v[2]+=.03
            w[1]+=.1
        rows.append(tuple(o+v+a+w+[.008]))
    return rows

def flatten(groups):
    return [x for _,ts in groups for tri in ts for p in tri for x in p]

def write(path,data):
    path.write_bytes(struct.pack(f"<{len(data)}d",*data))

def main():
    source=Path(os.environ["APEX_COMPONENT_EXPORT_DIR"])
    dest=Path(os.environ["APEX_ARTICULATED_FIXTURE_DIR"])
    dest.mkdir(parents=True,exist_ok=True)
    reports=[]
    # Small exhaustive check of spatial hash including adjacent cell boundary.
    aa=[(0,0,0,.25,.25,.25),(.5,0,0,.75,.25,.25)]
    bb=[(.25+GUARD/2,0,0,.4,.1,.1),(.76,0,0,.8,.1,.1)]
    assert pairs(aa,bb)==[(i,j+len(aa)) for i,a in enumerate(aa) for j,b in enumerate(bb) if overlaps(a,b)]
    for name in ("dry_01","wet_01"):
        raw,groups,offset=load(source/(name+".bin"))
        counts=[[len(ts) for _,ts in side] for side in groups]
        coords=flatten(groups[0])+flatten(groups[1])
        assert len(coords)==2*FACES*9
        data=[3065105,2*FACES,GROUPS,3]+counts[0]+counts[1]+coords
        rows=[]
        for state in range(3):
            ma=motion(0,groups[0],offset,state)
            mb=motion(1,groups[1],offset,state)
            ba,ca=boxes(groups[0],ma,True)
            bc,cb=boxes(groups[1],mb,True)
            expected=pairs(ba,bc)
            assert 0<len(expected)<=100000
            assert ca+cb==2*FACES*3*SAMPLES
            changed=196 if state!=1 else 8
            computed=2*FACES if state!=1 else sum(counts[side][g] for side in range(2) for g in (0,17,51,97))
            data.extend([changed,computed,len(expected)])
            data.extend(x for m in ma+mb for x in m)
            data.extend(x for p in expected for x in p)
            rows.append(dict(state=state,pairs=len(expected),computed_components=changed,computed_triangles=computed,sampled_vertices=ca+cb))
            print("APEX_ARTICULATED_ORACLE_CASE "+json.dumps(dict(name=name,**rows[-1])),flush=True)
        path=dest/(name+".bin")
        write(path,data)
        reports.append(dict(name=name,source_sha256=hashlib.sha256(raw).hexdigest(),fixture_sha256=hashlib.sha256(path.read_bytes()).hexdigest(),rows=rows))
    out=dict(status="PASS",scope="original full mesh, controlled AABB pivots, independent quaternion/grid oracle",cases=6,sampled_vertices=2*6*FACES*3*SAMPLES,reports=reports)
    (dest/"oracle.json").write_text(json.dumps(out,indent=2)+"\n")
    print("APEX_ARTICULATED_ORACLE "+json.dumps(out),flush=True)

if __name__=="__main__":
    main()
