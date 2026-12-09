"""Independent full-inventory mixed-motion candidate reference.

Reuse the qualified rational envelopes, not native bounds, and independently
enumerate overlaps via a spatial hash. Preserve original component and face
order, with explicit local-coordinate provenance. Fixed root offsets only.
"""
import itertools,json,math,os,struct
from pathlib import Path
from fractions import Fraction as F
from body_oracle import directed
FACES=28928
GUARD=1e-7
CELL=.125

def read(path):
    raw=path.read_bytes()
    assert len(raw)%8==0
    return struct.unpack(f"<{len(raw)//8}d",raw)

def write(path,x):
    path.write_bytes(struct.pack(f"<{len(x)}d",*x))

def cells(b):
    lo=[math.floor((b[k]-GUARD)/CELL) for k in range(3)]
    hi=[math.floor((b[k+3]+GUARD)/CELL) for k in range(3)]
    assert math.prod(hi[k]-lo[k]+1 for k in range(3))<=100000
    return itertools.product(*(range(lo[k],hi[k]+1) for k in range(3)))

def overlap(a,b):
    return all(a[k]-b[k+3]<=GUARD and b[k]-a[k+3]<=GUARD for k in range(3))

def pairs(a,b):
    grid={}
    for j,box in enumerate(b):
        for c in cells(box):
            grid.setdefault(c,[]).append(j)
    out=[]
    for i,box in enumerate(a):
        possible=set()
        for c in cells(box):
            possible.update(grid.get(c,()))
        out.extend((i,j+len(a)) for j in sorted(possible) if overlap(box,b[j]))
        assert len(out)<=1000000
    return out

def main():
    obj=json.loads(Path(os.environ["APEX_JOINT_EXPORT"]).read_text())
    dest=Path(os.environ["APEX_MIXED_FIXTURE"])
    dest.mkdir(parents=True,exist_ok=True)
    sources={}
    for kind,env,stride,n,extra in (
        (1,"APEX_WHEEL_FIXTURE",15,10208,6),
        (2,"APEX_BODY_FIXTURE",24,18144,4),
        (3,"APEX_LINK_FIXTURE",26,576,4)):
        d=Path(os.environ[env])
        coords,rows,boxes=(read(d/name) for name in ("geometry.bin","rows.bin","expected.bin"))
        assert len(coords)==9*(n+extra) and len(rows)==stride*(n+extra) and len(boxes)==6*(n+extra)
        sources[kind]=(coords,rows,boxes,stride,n)
    offsets={1:0,2:0,3:0}
    coords=[];counts=[];motion=[];bounds=[];types=[]
    inventory=obj["parts"]
    assert len(inventory)==98
    for part in inventory:
        kind=1 if part["kind"]=="wheel" else 3 if part["kind"]=="link" else 2
        local=part["spin_local"] if kind==1 else part["body_local"] if kind==2 else part["local"]
        n=part["faces"];start=offsets[kind];end=start+n
        xyz,rows,boxes,stride,total=sources[kind]
        assert end<=total and len(local)==9*n and tuple(local)==xyz[9*start:9*end]
        payload=rows[start*stride+1:(start+1)*stride]
        for j in range(start,end):
            assert rows[j*stride]==j and rows[j*stride+1:(j+1)*stride]==payload
            bounds.append(boxes[6*j:6*j+6])
        motion.append([kind]+list(payload)+[0.]*(25-len(payload)))
        coords.extend(local);counts.append(n);types.extend([kind]*n)
        offsets[kind]=end
    assert offsets=={1:10208,2:18144,3:576}
    assert len(coords)==9*FACES and len(bounds)==FACES and sum(counts)==FACES
    # Independent local reference in original full-inventory order.
    write(dest/"local-bounds.bin",[x for box in bounds for x in box])
    # Source fixture envelopes are already outward-rounded binary64.
    # Translate these rational endpoints outward independently, using
    # exactly representable offsets and verify root addition is exact.
    data=[3065107,FACES,98,3]+counts+coords
    reports=[]
    for name,shift in (("separated",(4.,0.,0.)),("side",(.875,0.,.125)),("rear",(0.,0.,2.0))):
        moved=[]
        for row in motion:
            q=row.copy()
            for k in range(3):
                x=q[10+k];q[10+k]+=shift[k]
                assert F(q[10+k])==F(x)+F(shift[k])
            moved.append(q)
        shifted=[tuple(directed(F(x)+F(shift[k%3]),k<3) for k,x in enumerate(box)) for box in bounds]
        expected=pairs(bounds,shifted)
        assert (len(expected)==0)==(name=="separated"),(name,len(expected))
        by_kind={}
        for i,j in expected:
            key=f"{types[i]}:{types[j-FACES]}"
            by_kind[key]=by_kind.get(key,0)+1
        data.extend([len(expected)]+[x for row in motion+moved for x in row]+[x for pair in expected for x in pair])
        reports.append(dict(name=name,pairs=len(expected),by_kind=by_kind))
        print("APEX_MIXED_ORACLE_CASE "+json.dumps(reports[-1]),flush=True)
    # Starting from rear, change exactly one component of each type on B.
    # Restore those components to their original root, keeping all others
    # at rear offset. This deliberately exercises link-link candidates.
    chosen=[next(i for i,row in enumerate(motion) if row[0]==kind) for kind in (1,2,3)]
    selected=[row.copy() for row in moved]
    selected_boxes=list(shifted)
    for g in chosen:
        selected[g]=motion[g].copy()
        start=sum(counts[:g]);end=start+counts[g]
        selected_boxes[start:end]=bounds[start:end]
    changed=sum(counts[g] for g in chosen)
    expected=pairs(bounds,selected_boxes)
    link_pairs=sum(types[i]==3 and types[j-FACES]==3 for i,j in expected)
    assert link_pairs>0 and 0<changed<FACES and len(expected)>0
    write(dest/"selective.bin",[changed,len(expected)]+[x for row in selected for x in row]+[x for pair in expected for x in pair])
    report=dict(status="PASS",changed_components=3,computed_triangles=changed,reused_triangles=2*FACES-changed,pairs=len(expected),link_pairs=link_pairs,groups=chosen)
    (dest/"selective-oracle.json").write_text(json.dumps(report,indent=2)+"\n")
    print("APEX_MIXED_SELECTIVE_ORACLE "+json.dumps(report),flush=True)
    # Small independent hash check at a cell boundary with guard.
    a=[(0,0,0,.125,.125,.125),(.5,0,0,.75,.25,.25)]
    b=[(.125+GUARD/2,0,0,.3,.1,.1)]
    assert pairs(a,b)==[(i,j+len(a)) for i,x in enumerate(a) for j,y in enumerate(b) if overlap(x,y)]
    write(dest/"mixed.bin",data)
    result=dict(status="PASS",cases=3,triangles=2*FACES,components=196,original_inventory=True,pairs=sum(r["pairs"] for r in reports),reports=reports)
    (dest/"oracle.json").write_text(json.dumps(result,indent=2)+"\n")
    print("APEX_MIXED_ORACLE "+json.dumps(result),flush=True)
if __name__=="__main__":main()
