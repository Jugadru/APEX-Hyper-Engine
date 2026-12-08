"""Independent exact plane-contact oracle for the frozen parallel-triangle family.
Not a general coplanar triangle or production CCD solver. No native state changes.
"""
import json, math, sys
from pathlib import Path
from fractions import Fraction as F
p=Path(sys.argv[1])
rows=[json.loads(x.split(" ",1)[1]) for x in (p/"native.log").read_text().splitlines() if x.startswith("APEX_COPLANAR_NATIVE ")]
# Independently encode all original heights in integer quarter-metre units.
heights=[(4,-4),(4,0),(4,2),(4,8),(1,-2),(8,1),(-4,4),(-4,-1)]
for i in range(128):
    a=1+((17*i)%16)
    b=(-a,0,1+((7*i)%8),a+4)[i%4]
    if i%3==0:a,b=-a,-b
    heights.append((a,b))
assert len(rows)==len(heights)==136 and [x["id"] for x in rows]==list(range(8,144))
cases=[];counts={"witnessed":0,"separated":0,"native_unresolved":0,"exact_contact":0}
for row,(a,b) in zip(rows,heights):
    h0,h1=F(a,4),F(b,4)
    assert F(row["h0"])==h0 and F(row["h1"])==h1 and row["repeat_equal"]
    assert 0<=row["lo"]<=row["hi"]<=1 and 1<=row["nodes"]<=65536
    lo,hi=F(row["lo"]),F(row["hi"])
    delta=h1-h0
    root=-h0/delta if delta else None
    result=dict(id=row["id"],native=row)
    if root is None or not 0<=root<=1:
        assert h0*h1>0 and row["status"]==3
        assert min(abs(h0),abs(h1))>0
        result.update(exact_status="NO_CONTACT",min_plane_gap=str(min(abs(h0),abs(h1))))
        counts["separated"]+=1
    else:
        counts["exact_contact"]+=1
        # A strict plane separation before root, and a common interior point
        # with exact barycentric coordinates (1/2, 1/4, 1/4) at root.
        assert h0!=0 and h0+delta*root==0
        assert (h0+delta*(root/2))*h0>0
        assert lo<=root<=hi
        bary=(F(1,2),F(1,4),F(1,4))
        assert sum(bary)==1 and all(x>0 for x in bary)
        tri=((F(0),F(0),F(0)),(F(2),F(0),F(0)),(F(0),F(0),F(2)))
        witness=tuple(sum(bary[j]*tri[j][k] for j in range(3)) for k in range(3))
        moved=tuple(witness[k]+(h0+delta*root if k==1 else 0) for k in range(3))
        assert witness==moved==(F(1,2),F(0),F(1,2))
        # Nearest binary64 time cannot be promoted to an exact root without proof.
        t=float(root);ft=F(t)
        if ft==root:lower=upper=t
        elif ft<root:lower,upper=t,math.nextafter(t,math.inf)
        else:lower,upper=math.nextafter(t,-math.inf),t
        assert F(lower)<=root<=F(upper)
        if lower!=upper:assert math.nextafter(lower,math.inf)==upper
        if row["status"]==4:
            counts["witnessed"]+=1
            assert F(row["hi"])==root and row["hi"]-row["lo"]<2e-6
        else:
            assert row["status"]==2
            counts["native_unresolved"]+=1
        result.update(exact_status="CONTACT",exact_time=str(root),common_point=[str(x) for x in witness],binary64_enclosure=[lower,upper],enclosure_width=upper-lower,exact_upper_sample=(F(row["hi"])==root))
    cases.append(result)
unresolved=[x for x in cases if x["native"]["status"]==2]
assert counts==dict(witnessed=67,separated=68,native_unresolved=1,exact_contact=68),counts
assert len(unresolved)==1 and unresolved[0]["id"]==12 and unresolved[0]["exact_time"]=="1/3"
report=dict(status="PASS",scope="exact parallel congruent triangles, linear normal translation, no rotation, no production activation",counts=counts,unresolved_native=unresolved,rows=cases)
(p/"result.json").write_text(json.dumps(report,indent=2)+"\n")
print("APEX_COPLANAR_ORACLE "+json.dumps({k:v for k,v in report.items() if k!="rows"}))
