"""Independent binary64 reconstruction of real Godot node transforms.
A rigid classification applies only to endpoint affine maps, not to a
continuous interpolant. Non-rigid endpoints must not enter rigid CCD.
"""
import collections
import hashlib
import json
import math
import os
from pathlib import Path

TOL=2e-6  # source Godot Vector3/Basis are single precision
GRAM_TOL=2e-6

def dot(a,b): return math.fsum(x*y for x,y in zip(a,b))
def sub(a,b): return tuple(x-y for x,y in zip(a,b))
def cross(a,b): return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
def norm(a): return math.hypot(*a)
def apply(t,p): return tuple(math.fsum(t[j][k]*p[j] for j in range(3))+t[3][k] for k in range(3))
def gram(t): return [dot(t[i],t[j]) for i in range(3) for j in range(3)]
def det(t): return dot(t[0],cross(t[1],t[2]))
def rotate(p,center,u,angle):
    x=sub(p,center)
    c,s=math.cos(angle),math.sin(angle)
    v=cross(u,x)
    proj=dot(u,x)
    return tuple(center[k]+c*x[k]+s*v[k]+(1-c)*u[k]*proj for k in range(3))
def chunks(a):
    assert len(a)%3==0
    return zip(a[::3],a[1::3],a[2::3])

def main():
    source=Path(os.environ["APEX_JOINT_EXPORT"])
    raw=source.read_bytes()
    obj=json.loads(raw)
    assert obj["schema"]==3065106
    parts,states=obj["parts"],obj["states"]
    assert len(parts)==98 and len(states)==3 and sum(p["faces"] for p in parts)==28928
    assert len({p["path"] for p in parts})==98
    kinds=collections.Counter(p["kind"] for p in parts)
    assert set(kinds)=={"wheel","link","chassis","drs"} and kinds["link"]==8 and kinds["drs"]>=1
    assert {p["index"] for p in parts if p["kind"]=="wheel"}==set(range(4))
    assert {p["index"] for p in parts if p["kind"]=="link"}==set(range(8))
    phase=-obj["distance_mm"]/1000/obj["wheel_radius"]
    max_reconstruction=max_wheel=max_anchor=0.
    vertices=wheel_vertices=0
    classifications=collections.Counter()
    nonrigid=[]
    for state in states:
        assert len(state["parts"])==98 and len(state["wheels"])==4 and len(state["links"])==8
        for link in state["links"]:
            for end in ("inner","outer"):
                err=norm(sub(link[end],link["expected_"+end]))
                max_anchor=max(max_anchor,err)
                assert err<=TOL
    for i,part in enumerate(parts):
        local=part["local"]
        assert len(local)==part["faces"]*9
        ts=[s["parts"][i]["transform"] for s in states]
        ws=[s["parts"][i]["world"] for s in states]
        assert all(len(w)==len(local) for w in ws)
        assert all(math.isfinite(x) for t in ts for v in t for x in v)
        assert all(det(t)>1e-12 for t in ts)
        for t,w in zip(ts,ws):
            for v,actual in zip(chunks(local),chunks(w)):
                err=norm(sub(apply(t,v),actual))
                max_reconstruction=max(max_reconstruction,err)
                assert err<=TOL,(part["path"],err)
                vertices+=1
        for a,b in ((0,1),(1,2)):
            gap=max(abs(x-y) for x,y in zip(gram(ts[a]),gram(ts[b])))
            rigid=gap<=GRAM_TOL
            classifications[(a,b,part["kind"],"rigid_endpoint" if rigid else "nonrigid_endpoint")]+=1
            if not rigid:
                nonrigid.append(dict(path=part["path"],kind=part["kind"],transition=[a,b],gram_delta=gap))
        if part["kind"]=="wheel":
            n=part["index"]
            w0,w1,w2=(s["wheels"][n] for s in states)
            assert w0["path"]==w1["path"]==w2["path"]
            assert abs(math.remainder(w1["phase"]-w0["phase"]-phase,math.tau))<=TOL
            assert norm(sub(w0["mount"][3],w1["mount"][3]))<=TOL
            u=w0["axis"]
            assert abs(norm(u)-1)<=TOL and norm(sub(u,w1["axis"]))<=TOL
            for v0,v1,v2 in zip(*(chunks(w) for w in ws)):
                err=norm(sub(rotate(v0,w0["mount"][3],u,phase),v1))
                max_wheel=max(max_wheel,err)
                assert err<=TOL,(part["path"],err)
                assert norm(sub(v1,v2))<=TOL
                wheel_vertices+=1
    assert vertices==3*28928*3
    assert wheel_vertices>0 and classifications[(0,1,"wheel","nonrigid_endpoint")]==0
    assert any(x["kind"]=="link" and x["transition"]==[1,2] for x in nonrigid)
    assert any(x["kind"]=="chassis" and x["transition"]==[1,2] for x in nonrigid)
    assert not any(x["transition"]==[0,1] for x in nonrigid)
    result=dict(status="PASS",scope="real model joints, controlled preview endpoints; no live CCD",
                components=98,triangles=28928,states=3,vertices=vertices,
                wheel_axes=4,links=8,wheel_vertices=wheel_vertices,
                max_reconstruction_error=max_reconstruction,max_wheel_error=max_wheel,max_anchor_error=max_anchor,
                source_sha256=hashlib.sha256(raw).hexdigest(),kinds=dict(kinds),
                classifications=[dict(transition=[a,b],kind=k,classification=c,count=n) for (a,b,k,c),n in sorted(classifications.items())],
                nonrigid=nonrigid,nonrigid_count=len(nonrigid))
    dest=Path(os.environ["APEX_JOINT_REPORT"])
    dest.write_text(json.dumps(result,indent=2)+"\n")
    print("APEX_JOINT_ORACLE "+json.dumps({k:v for k,v in result.items() if k!="nonrigid"}))
if __name__=="__main__":
    main()
