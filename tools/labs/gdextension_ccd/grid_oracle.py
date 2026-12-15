"""Independent rational fleet root/triangle oracle for controlled multi-pair layouts.
Static global yaw and integer translations of the certified local motion boxes.
Four three-vehicle clusters exercise nonzero IDs and connected overlap graphs.
No native TLAS traversal or native world bounds are used.
"""
import json,os
from pathlib import Path
from fractions import Fraction as F
from mixed_oracle import read,write,pairs,FACES
from fleet_oracle import hull,translate,static,separate
from global_oracle import ref

def main():
    src=Path(os.environ["APEX_MIXED_FIXTURE"])
    dst=Path(os.environ["APEX_GRID_FIXTURE"])
    dst.mkdir(parents=True,exist_ok=True)
    raw=read(src/"local-bounds.bin")
    assert len(raw)==6*FACES
    local=[raw[i:i+6] for i in range(0,len(raw),6)]
    # Rational global box reference at each z; integer x offsets can be
    # translated outward independently without relying on native arithmetic.
    zboxes={z:[ref(box,static(0.,float(z))) for box in local] for z in (0,2,4)}
    zroots={z:hull(boxes) for z,boxes in zboxes.items()}
    cache={}
    initial=[(8.*g,2.*j) for g in range(4) for j in range(3)]+[(8.*g,0.) for g in range(4,16)]
    assert len(initial)==24
    moved=list(initial);moved[1]=(160.,0.)
    data=[3065110,FACES,24,2]
    reports=[]
    for name,layout in (("clusters",initial),("moved",moved)):
        roots=[translate(zroots[z],(x,0.,0.)) for x,z in layout]
        expected_roots=[];all_pairs=[];counts=[];ordered=[]
        for i in range(24):
            for j in range(i+1,24):
                if separate(roots[i],roots[j]):
                    counts.append(0);continue
                expected_roots.append((i,j))
                xi,zi=layout[i];xj,zj=layout[j]
                # Only overlapping cluster pairs use the same x. For those
                # exact common translation preserves the rational overlap
                # relationship. Recheck with actual translated reference
                # boxes once per distinct (x,zA,zB) to avoid any float tie.
                assert xi==xj
                key=(xi,zi,zj)
                if key not in cache:
                    a=[translate(box,(xi,0.,0.)) for box in zboxes[zi]]
                    b=[translate(box,(xj,0.,0.)) for box in zboxes[zj]]
                    cache[key]=pairs(a,b)
                found=[(i*FACES+a,j*FACES+b-FACES) for a,b in cache[key]]
                counts.append(len(found));ordered.extend(found);all_pairs.extend(found)
        all_pairs.sort()
        assert len(all_pairs)==len(set(all_pairs)) and len(counts)==276
        assert 1<len(expected_roots)<276 and 0<len(all_pairs)<=1000000
        assert sum(n>0 for n in counts)>1
        data.extend([v for x,z in layout for v in static(x,z)])
        data.extend([len(expected_roots),len(all_pairs)])
        data.extend(v for p in expected_roots for v in p)
        data.extend(v for p in all_pairs for v in p)
        data.extend(counts)
        data.extend(v for p in ordered for v in p)
        report=dict(name=name,vehicle_pairs=len(expected_roots),triangle_pairs=len(all_pairs),nonempty_pairs=sum(n>0 for n in counts),pair_checks=276,first_nonempty=next(n for n in counts if n))
        reports.append(report)
        print("APEX_GRID_ORACLE_CASE "+json.dumps(report),flush=True)
    assert reports[1]["vehicle_pairs"]<reports[0]["vehicle_pairs"] and reports[1]["triangle_pairs"]<reports[0]["triangle_pairs"]
    write(dst/"grid.bin",data)
    result=dict(status="PASS",instances=24,cases=2,triangles=24*FACES,components=24*98,vehicle_pair_checks=552,reports=reports)
    (dst/"oracle.json").write_text(json.dumps(result,indent=2)+"\n")
    print("APEX_GRID_ORACLE "+json.dumps(result),flush=True)
if __name__=="__main__":main()
