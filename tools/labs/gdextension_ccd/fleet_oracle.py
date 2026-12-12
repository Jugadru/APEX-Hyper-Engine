"""GEO-07B: independent fleet reference, not an all-pairs native oracle.
Use prior rational global fixture for lateral/rear. Prove separation of
remaining instances by exact rational interval hulls, then compute the
selective local case independently from original rational triangle boxes.
"""
from fractions import Fraction as F
import json,os
from pathlib import Path
from mixed_oracle import read,write,pairs,FACES
from body_oracle import directed
from global_oracle import ref

def hull(boxes):
    return tuple([min(x[k] for x in boxes) for k in range(3)]+[max(x[k] for x in boxes) for k in range(3,6)])
def translate(box,shift):
    return tuple(directed(F(x)+F(shift[k%3]),k<3) for k,x in enumerate(box))
def static(x=0.,z=0.):
    return [0.,0.]+[x,0.,z]*3
def separate(a,b):
    return any(F(a[k+3])+F(1e-7)<F(b[k]) or F(b[k+3])+F(1e-7)<F(a[k]) for k in range(3))

def main():
    m=Path(os.environ["APEX_MIXED_FIXTURE"])
    g=Path(os.environ["APEX_GLOBAL_FIXTURE"])
    dst=Path(os.environ["APEX_FLEET_FIXTURE"])
    dst.mkdir(parents=True,exist_ok=True)
    flat=read(m/"local-bounds.bin")
    local=[flat[i:i+6] for i in range(0,len(flat),6)]
    assert len(local)==FACES
    raw=read(g/"global.bin")
    assert raw[:3]==(3065108.,float(FACES),3.)
    pos=3;world=[]
    for name in ("separated","lateral","rear"):
        a,b,n=raw[pos:pos+11],raw[pos+11:pos+22],int(raw[pos+22])
        pos+=23
        aa=[raw[i:i+6] for i in range(pos,pos+6*FACES,6)]
        pos+=6*FACES
        bb=[raw[i:i+6] for i in range(pos,pos+6*FACES,6)]
        pos+=6*FACES
        ids=raw[pos:pos+2*n];pos+=2*n
        world.append((name,a,b,n,hull(aa),hull(bb),ids))
    assert pos==len(raw)
    raw=read(m/"mixed.bin");counts=list(map(int,raw[4:102]))
    sel=json.loads((m/"selective-oracle.json").read_text())
    chosen=sel["groups"];assert len(chosen)==3
    selected=set()
    for j in chosen:
        selected.update(range(sum(counts[:j]),sum(counts[:j+1])))
    assert len(selected)==sel["computed_triangles"]
    aa=[ref(x,static()) for x in local]
    rear_local=[translate(x,(0.,0.,2.)) for x in local]
    bb=[ref(x,static()) for x in rear_local]
    cc=[aa[i] if i in selected else bb[i] for i in range(FACES)]
    expected=pairs(aa,bb);selective=pairs(aa,cc)
    assert expected and selective and expected!=selective
    data=[3065109,FACES,len(expected),len(selective),len(selected)]
    data.extend(x for p in expected for x in p)
    data.extend(x for p in selective for x in p)
    write(dst/"fleet.bin",data)
    # Independent separation certificate for all non-(0,1) pairs, for
    # all tested local/global states, including the local mutation.
    far=[hull([ref(hull(local),static(8.*(i-1)))]) for i in range(2,24)]
    states=[(w[4],w[5]) for w in world[1:]]+[(hull(aa),hull(bb)),(hull(aa),hull(cc))]
    checked=0
    for a,b in states:
        boxes=[a,b]+far
        for i in range(24):
            for j in range(i+1,24):
                if (i,j)==(0,1):continue
                assert separate(boxes[i],boxes[j]),(i,j)
                checked+=1
    report=dict(status="PASS",scales=[2,8,16,24],separation_checks=checked,rear_local_pairs=len(expected),selective_pairs=len(selective),selective_triangles=len(selected))
    (dst/"oracle.json").write_text(json.dumps(report,indent=2)+"\n")
    print("APEX_FLEET_ORACLE "+json.dumps(report),flush=True)
if __name__=="__main__":main()
