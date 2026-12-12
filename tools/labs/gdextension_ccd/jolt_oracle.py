"""Independent 1D momentum/restitution oracle for JOLT-01A.
Controlled spheres only: no APEX mesh substitution, CCD or live authority.
"""
import csv,hashlib,json,math,sys
from fractions import Fraction as F
from pathlib import Path

# id, masses (kg), initial longitudinal velocities (m/s), e, transverse offset (m)
CASES=[
    (0,1000,1000,4,-2,1,0),
    (1,900,1200,5,-3,.5,0),
    (2,1200,800,6,-2,.25,0),
    (3,1000,1000,3,-3,0,0),
    (4,800,1600,6,-4,.75,0),
    (5,1600,800,3,-1,.5,0),
    (6,1000,1200,-2,2,.5,0),
    (7,900,1200,5,-3,.5,2),
]
STEPS=480
DT=1/STEPS
VELOCITY_TOL=0.03
MOMENTUM_REL_TOL=2e-5
ENERGY_REL_TOL=0.005
PENETRATION_TOL=0.03
CONTACT_TIME_TOL=0.02

def generate(root):
    root.mkdir(parents=True,exist_ok=True)
    (root/"cases.txt").write_text("".join(" ".join(map(str,c))+"\n" for c in CASES))

def oracle(c):
    _,m1,m2,u1,u2,e,y=map(F,c)
    hit=y==0 and u1>u2
    if not hit:return False,u1,u2,None
    v1=(m1*u1+m2*u2-m2*e*(u1-u2))/(m1+m2)
    v2=(m1*u1+m2*u2+m1*e*(u1-u2))/(m1+m2)
    return True,v1,v2,F(2)/(u1-u2)

def audit(root):
    paths=[root/f"jolt-{w}-{trial}.csv" for w in (1,2,4) for trial in (0,1)]
    data=paths[0].read_bytes()
    for p in paths[1:]:
        assert p.read_bytes()==data,("nondeterministic trace",str(p))
    with paths[0].open(newline="") as f:
        rows=list(csv.DictReader(f))
    assert len(rows)==len(CASES)*(STEPS+1)
    reports=[]
    for c in CASES:
        i,m1,m2,u1,u2,e,y=c
        seq=rows[i*(STEPS+1):(i+1)*(STEPS+1)]
        hit,v1,v2,toi=oracle(c)
        assert [int(x["case"]) for x in seq]==[i]*(STEPS+1)
        assert [int(x["step"]) for x in seq]==list(range(STEPS+1))
        initial=seq[0]
        assert [float(initial[k]) for k in ("x1","y1","z1","vx1","x2","y2","z2","vx2")]==[-1.5,0,0,u1,1.5,y,0,u2]
        max_pen=max_p=max_trans=0.
        prev=0
        first=None
        p0=m1*u1+m2*u2
        pscale=m1*abs(u1)+m2*abs(u2)
        e0=.5*(m1*u1*u1+m2*u2*u2)
        for j,row in enumerate(seq):
            a={k:float(v) for k,v in row.items()}
            assert all(math.isfinite(x) for x in a.values())
            count=int(row["contacts"])
            assert count>=prev
            if count and first is None:first=j*DT
            prev=count
            d=math.dist((a["x1"],a["y1"],a["z1"]),(a["x2"],a["y2"],a["z2"]))
            max_pen=max(max_pen,max(0.,1.-d))
            max_p=max(max_p,abs(m1*a["vx1"]+m2*a["vx2"]-p0)/pscale)
            max_trans=max(max_trans,abs(a["y1"]),abs(a["y2"]-y),abs(a["z1"]),abs(a["z2"]),
                          *(abs(a[k]) for k in ("vy1","vz1","vy2","vz2","wx1","wy1","wz1","wx2","wy2","wz2")))
            ke=.5*(m1*a["vx1"]**2+m2*a["vx2"]**2)
            assert ke<=e0*(1+ENERGY_REL_TOL),(i,j,"energy increase")
            if not hit:
                assert count==0 and abs(a["x1"]-(-1.5+u1*j*DT))<=1e-5 and abs(a["x2"]-(1.5+u2*j*DT))<=1e-5
        f1,f2=float(seq[-1]["vx1"]),float(seq[-1]["vx2"])
        err=max(abs(f1-float(v1)),abs(f2-float(v2)))
        expected_energy=.5*(m1*float(v1)**2+m2*float(v2)**2)
        actual_energy=.5*(m1*f1*f1+m2*f2*f2)
        energy_err=abs(actual_energy-expected_energy)/e0
        assert err<=VELOCITY_TOL,(i,"velocity",err)
        assert max_p<=MOMENTUM_REL_TOL,(i,"momentum",max_p)
        assert energy_err<=ENERGY_REL_TOL,(i,"energy",energy_err)
        assert max_pen<=PENETRATION_TOL,(i,"penetration",max_pen)
        assert max_trans<=1e-6,(i,"transverse",max_trans)
        assert (first is not None)==hit
        if hit:assert abs(first-float(toi))<=CONTACT_TIME_TOL,(i,"contact time",first,float(toi))
        reports.append(dict(case=i,hit=hit,first_contact_sample_s=first,analytic_toi_s=float(toi) if hit else None,
                            expected_v=[float(v1),float(v2)],actual_v=[f1,f2],velocity_error=err,
                            momentum_relative_error=max_p,energy_relative_error=energy_err,penetration_m=max_pen,
                            transverse_error=max_trans))
    result=dict(status="PASS",scope="isolated Jolt discrete two-sphere response, no APEX authority",
                cases=8,impact_cases=6,negative_controls=2,steps_per_case=STEPS,workers=[1,2,4],
                repeats_per_mode=2,total_state_rows=6*len(rows),exact_replay_rows=5*len(rows),
                sha256=hashlib.sha256(data).hexdigest(),reports=reports,
                max_velocity_error=max(x["velocity_error"] for x in reports),
                max_momentum_relative_error=max(x["momentum_relative_error"] for x in reports),
                max_energy_relative_error=max(x["energy_relative_error"] for x in reports),
                max_penetration_m=max(x["penetration_m"] for x in reports))
    (root/"jolt-result.json").write_text(json.dumps(result,indent=2)+"\n")
    print("APEX_JOLT_ORACLE "+json.dumps(result),flush=True)
if __name__=="__main__":
    assert len(sys.argv)==3
    root=Path(sys.argv[2])
    {"generate":generate,"audit":audit}[sys.argv[1]](root)
