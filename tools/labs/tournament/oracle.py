"""Restricted exact oracle for the frozen R2 dyadic translation fixtures only."""
from fractions import Fraction as F
import json, math, re, sys
from pathlib import Path
FAIL_IDS=[3,7,8,9,12,14,16,17,20,21,32,33,36,37,48,49,52,53,64,65,68,69,80,81,84,85,96,97,100,101,112,113,116,117,128,129,132,133]
def heights():
    h=[(4,-4),(4,0),(4,2),(4,8),(1,-2),(8,1),(-4,4),(-4,-1)]
    for i in range(128):
        a=1+(i*17)%16
        b=(-a,0,1+(i*7)%8,a+4)[i%4]
        h.append((-a,-b) if i%3==0 else (a,b))
    return [(F(a,4),F(b,4)) for a,b in h]
def expected():
    # For the direct fixtures: distance along one normal, with orthogonal
    # projected point interior to face or crossing segments. Same for both types.
    p=[(F(1),F(-1),F(0)),(F(1),F(1,2),F(0)),(F(1),F(0),F(0)),(F(1),F(1,8),F(1,4))]
    def root(a,b,m):
        if a<0: a,b=-a,-b
        return (a-m)/(a-b) if b<=m and a>m else None
    return [root(*x) for x in p+p]+[root(a,b,F(0)) for a,b in heights()]
def verdict(rows,method):
    exp=expected()
    assert len(rows)==len(exp)==144
    assert [int(r["id"]) for r in rows]==list(range(144))
    failures=[]; misses=[]; falsepos=[]; max_early=F(0); late=[]
    for r,t in zip(rows,exp):
        hit=bool(int(r["observed_hit"]))
        i=int(r["id"])
        if hit!=(t is not None):
            failures.append(i)
            (falsepos if hit else misses).append(i)
            continue
        if not hit: continue
        x=float(r["observed_toi"])
        assert math.isfinite(x) and 0<=x<=1
        delta=t-F.from_float(x)
        max_early=max(max_early,delta)
        if delta < -F(1,10**12): late.append(i)
        if delta < -F(1,10**12) or delta>F(1,50000): failures.append(i)
    return dict(method=method,fixtures=144,contacts=74,separations=70,passed=144-len(failures),failed=len(failures),failure_ids=failures,false_negatives=misses,false_positives=falsepos,late=late,max_early=float(max_early),status="PASS" if not failures else "FAIL")
def read_native(path):
    return [dict(re.findall(r"(\w+)=([^ ]+)",line)) for line in Path(path).read_text().splitlines() if line.startswith("APEX_TICCD_FIXTURE id=")]
if __name__=="__main__":
    method,path,output,rc=sys.argv[1:]
    rows=read_native(path)
    result=verdict(rows,method)
    summary=[dict(re.findall(r"(\w+)=([^ ]+)",line)) for line in Path(path).read_text().splitlines() if line.startswith("APEX_TOURNAMENT_NATIVE method=")]
    assert len(summary)==1 and summary[0]["method"]==method
    result.update({k:int(summary[0][k]) for k in ("raw_calls","refined_calls","unresolved_queries","elapsed_ms")})
    if result["unresolved_queries"]:
        result["status"]="INCONCLUSIVE"
    print(json.dumps(result),flush=True)
    Path(output).write_text(json.dumps(result,indent=2)+"\n")
    # Baseline job verifies reproduction, not approval of the old solver.
    if method=="baseline":
        assert result["failure_ids"]==FAIL_IDS and int(rc)==1
    else:
        assert result["status"]=="PASS" and int(rc)==0
