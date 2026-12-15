"""IPC-01: controlled quadratic translation, no sporting authority.

Run under CPython 3.12 with the hash-locked ipctk wheel. The independent
oracle is rational polynomial roots, not another Tight Inclusion call.
IPC returns a conservative safe-step/possible impact, NOT a contact witness.
No point-point query: upstream v1.6.1 combines both trajectory errors by
max rather than sum in that path. Do not generalize this test to rotation.
"""
from fractions import Fraction as F
from importlib.metadata import version
import json
import math
from pathlib import Path
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[3]
# h(t)=a*t*t+b*t+c, exact first contact or None. Positive initial distance.
# Two-sided plane crossing is covered by reflection; each shape uses the
# same physical coordinates in native APEX, VF and EE feature probes.
MODELS = (
    ("linear_cross", 0, -2, 1, F(1, 2)),
    ("linear_end", 0, -1, 1, F(1)),
    ("linear_clear", 0, -1, 2, None),
    ("curve_hidden", 16, -16, 3, F(1, 4)),
    ("curve_tangent", 4, -4, 1, F(1, 2)),
    ("curve_clear", 4, -4, 2, None),
    ("accelerated_end", -1, 0, 1, F(1)),
    ("accelerated_cross", -4, 0, 1, F(1, 2)),
)
TOL = 1e-6
MAX_ITER = 1_000_000
RESCALING = 0.8
LATE_LIMIT = 1e-7
NATIVE_BRACKET_PAD = 2e-6

def require(ok, message):
    if not ok:
        raise RuntimeError(message)

def oracle():
    cases = []
    for name, a, b, c, root in MODELS:
        for scale in (F(1, 2), F(1), F(2)):
            aa, bb, cc = a * scale, b * scale, c * scale
            h = lambda t: aa*t*t + bb*t + cc
            candidates = [F(0), F(1)]
            if aa and 0 < -bb/(2*aa) < 1:
                candidates.append(-bb/(2*aa))
            require(h(F(0)) > 0, name + " initial separation")
            if root is None:
                require(min(map(h, candidates)) > 0, name + " clear oracle")
            else:
                require(h(root) == 0 and 0 < root <= 1, name + " exact root")
                if aa:
                    other = -bb/aa-root
                    require(not 0 < other < root, name + " earlier root")
            # Exact dyadic proof of the quadratic chord deviation formula.
            for l, r in ((F(0), F(1)), (F(0), F(1, 4)), (F(1, 4), F(3, 4))):
                for i in range(17):
                    t = l+(r-l)*F(i, 16)
                    chord = h(l)+(h(r)-h(l))*(t-l)/(r-l)
                    require(h(t)-chord == aa*(t-l)*(t-r), "chord identity")
                    require(abs(h(t)-chord) <= abs(aa)*(r-l)**2/4, "chord bound")
            cases.append((name, float(aa), float(bb), float(cc), root, scale))
    return cases

CPP = r"""
#define APEX_CCD_NO_MAIN
#include "ccd.cpp"
int main(){
  const V z{0,0,0}; const T tri{{z,V{2,0,0},V{0,0,2}}};
  double a,b,c;
  std::cout.precision(17);
  while(std::cin>>a>>b>>c){
    Row motion{tri,tri,V{0,c,0},V{0,b,0},V{0,2*a,0},z,z,0,inf,0};
    const Hit h=sweep({motion,1.0,0.0});
    std::cout<<h.status<<" "<<h.lo<<" "<<h.hi<<" "<<h.nodes<<"\n";
  }
  return std::cin.eof()?0:2;
}
"""

def native(cases):
    with tempfile.TemporaryDirectory(prefix="apex-ipc-native-") as d:
        src, exe = Path(d)/"probe.cpp", Path(d)/"probe"
        src.write_text(CPP)
        subprocess.run(["g++", "-std=c++17", "-O3", "-ffp-contract=off",
                        "-fno-fast-math", "-fno-associative-math",
                        "-I", str(ROOT/"tools/native_sat_30651"),
                        str(src), "-o", str(exe)], check=True, timeout=60)
        inp = "".join(f"{a:.17g} {b:.17g} {c:.17g}\n" for _,a,b,c,_,_ in cases)
        out = subprocess.run([str(exe)], input=inp, text=True,
                             capture_output=True, check=True, timeout=60)
        rows = [line.split() for line in out.stdout.splitlines()]
        require(len(rows)==len(cases), "native row accounting")
        return [(int(s),float(lo),float(hi),int(n)) for s,lo,hi,n in rows]

def run():
    import numpy as np
    import ipctk as ipc
    require(version("ipctk")=="1.6.1", "IPC version")
    require(version("numpy")=="2.2.6" and version("scipy")=="1.15.3", "dependency versions")
    class Trajectory(ipc.NonlinearTrajectory):
        def __init__(self, xyz, a=0., b=0., c=0.):
            super().__init__()
            self.xyz = np.array(xyz, dtype=np.float64)
            self.a, self.b, self.c = a,b,c
            self.bound_calls = 0
        def __call__(self,t):
            p = self.xyz.copy()
            p[1] += (self.a*t+self.b)*t+self.c
            return p
        def max_distance_from_linear(self,t0,t1):
            self.bound_calls += 1
            # Conservative rounding allowance for this bounded test domain;
            # zero curvature is exact. No reference TOI used by this callback.
            if self.a == 0:
                return 0.
            return math.nextafter(abs(self.a)*(t1-t0)**2/4 + 1e-14, math.inf)
    cases = oracle()
    nr = native(cases)
    solver = ipc.NonlinearCCD(TOL, MAX_ITER, RESCALING)
    rows = []
    errors = []
    hidden_misses = 0
    for (name,a,b,c,root,scale), (status,lo,hi,nodes) in zip(cases,nr):
        hit_expected = root is not None
        exact = float(root) if hit_expected else None
        native_ok = (status in (2,4) and lo <= exact+NATIVE_BRACKET_PAD and hi >= exact-NATIVE_BRACKET_PAD) if hit_expected else status==3
        if not native_ok:
            errors.append(f"{name}/{scale}: APEX status={status} interval={lo,hi}")
        for kind, coords in (
            ("VF", ((.25,0,.25),(0,0,0),(2,0,0),(0,0,2))),
            ("EE", ((-1,0,0),(1,0,0),(0,0,-1),(0,0,1))),
        ):
            # VF moving point, EE moving second edge; all other points fixed.
            traj = [Trajectory(p,a,b,c) if (i==0 if kind=="VF" else i>=2) else Trajectory(p)
                    for i,p in enumerate(coords)]
            fn = solver.point_triangle_ccd if kind=="VF" else solver.edge_edge_ccd
            linear = ipc.tight_inclusion.point_triangle_ccd if kind=="VF" else ipc.tight_inclusion.edge_edge_ccd
            start = time.perf_counter_ns()
            possible, toi = fn(*traj,0.,1.)
            elapsed = time.perf_counter_ns()-start
            raw_hit, raw_toi, actual = linear(*(p(0.) for p in traj), *(p(1.) for p in traj),
                 min_distance=0.,tmax=1.,tolerance=TOL,max_iterations=MAX_ITER,
                 no_zero_toi=False)
            # An IPC positive is a conservative step, not a verified collision.
            possible, raw_hit = bool(possible),bool(raw_hit)
            valid = not possible or (math.isfinite(toi) and 0 <= toi <= 1)
            late = possible and hit_expected and toi>exact+LATE_LIMIT
            ok = valid and possible==hit_expected and not late
            if not ok:
                errors.append(f"{name}/{scale}/{kind}: expected={hit_expected}, possible={possible}, toi={toi}")
            if name=="curve_hidden" and not raw_hit and possible:
                hidden_misses += 1
            row = dict(case=name,scale=str(scale),feature=kind,expected_toi=exact,
                       ipc_possible=possible,ipc_safe_step=float(toi) if possible and math.isfinite(toi) else None,
                       raw_linear_possible=raw_hit,raw_linear_toi=float(raw_toi) if raw_hit and math.isfinite(raw_toi) else None,
                       raw_linear_tolerance=float(actual) if math.isfinite(actual) else None,
                       bound_calls=sum(p.bound_calls for p in traj),elapsed_ns=elapsed,
                       apex_status=status,apex_lo=lo,apex_hi=hi,apex_nodes=nodes,
                       status="PASS" if ok and native_ok else "FAIL")
            rows.append(row)
            print("APEX_IPC_CASE "+json.dumps(row,allow_nan=False),flush=True)
    require(len(rows)==48 and len(cases)==24, "fixture accounting")
    if hidden_misses!=6:
        errors.append(f"expected 6 hidden-curve chord misses, got {hidden_misses}")
    result = dict(status="FAIL" if errors else "PASS",scope="controlled quadratic translation; no rotation or live authority",
        cases=len(cases),feature_queries=len(rows),hidden_linear_misses_recovered=hidden_misses,
        false_negatives=sum(r["expected_toi"] is not None and not r["ipc_possible"] for r in rows),
        false_positives=sum(r["expected_toi"] is None and r["ipc_possible"] for r in rows),
        apex_unresolved=sum(s==2 for s,_,_,_ in nr),exact_oracle_checks=24*3*17*2,
        max_conservative_anticipation=max([r["expected_toi"]-r["ipc_safe_step"] for r in rows
             if r["expected_toi"] is not None and r["ipc_safe_step"] is not None],default=0.),
        errors=errors,rows=rows)
    dest=Path(sys.argv[1])
    dest.parent.mkdir(parents=True,exist_ok=True)
    dest.write_text(json.dumps(result,indent=2,allow_nan=False)+"\n")
    print("APEX_IPC_RESULT "+json.dumps({k:v for k,v in result.items() if k!="rows"}),flush=True)
    return bool(errors)

if __name__=="__main__":
    if len(sys.argv)==2 and sys.argv[1]=="--oracle-only":
        print("APEX_IPC_ORACLE",len(oracle()),"cases; 2448 exact checks")
    elif len(sys.argv)==2:
        sys.exit(run())
    else:
        sys.exit("Usage: nonlinear_lab.py OUTPUT.json | --oracle-only")
