"""Strict standalone candidate gate; independent MPFR via gmpy2."""
import ctypes, hashlib, json, math, random, struct, sys, time
from pathlib import Path
import gmpy2
ROOT=Path(__file__).parent
LOCK={"sin.c":"0774c8130b3958db0321ec11a5c7984d76f68273","cos.c":"9a222dab8777abeb7afb49adcd23db6603b9cb54","LICENSE":"62c22f7a59ee16fdab81e892ce572ef275d782b6"}
for name,expected in LOCK.items():
    b=(ROOT/"vendor"/name).read_bytes()
    assert hashlib.sha1(b"blob "+str(len(b)).encode()+b"\0"+b).hexdigest()==expected,name
def bits(x): return struct.pack(">d",x).hex()
def val(n): return struct.unpack(">d",struct.pack(">Q",n))[0]
lib=ctypes.CDLL(str(Path(sys.argv[1]).resolve()))
ctx=gmpy2.ieee(64)
rng=random.Random(0x47414c14)
xs=[0.,-0.,math.nextafter(0.,1.),-math.nextafter(0.,1.),sys.float_info.max,-sys.float_info.max]
for k in range(-128,129):
    x=k*math.pi/2
    xs.extend([x,math.nextafter(x,-math.inf),math.nextafter(x,math.inf)])
for _ in range(20000):
    x=val(rng.getrandbits(64))
    if math.isfinite(x): xs.append(x)
# Mandatory frozen R4 Linux GCC angle, cosine, sine words.
legacy={}
for line in (ROOT/"r4_angles.txt").read_text().splitlines():
    case,angle,cosine,sine=map(int,line.split())
    assert case not in legacy
    legacy[case]=(val(angle),val(cosine),val(sine))
assert set(legacy)=={229,231,262,264,270,278,298,315,385,386,398,407,414,431,433,434,446,449,452,454,458}
assert len(xs)==20767
xs.extend(x[0] for x in legacy.values())
errors=[]; legacy_errors=[]; timings={}
for name,index in [("sin",2),("cos",1)]:
    fn=getattr(lib,"cr_"+name);fn.argtypes=[ctypes.c_double];fn.restype=ctypes.c_double
    oracle=getattr(gmpy2,name)
    for x in xs:
        with gmpy2.context(ctx):
            expected=float(oracle(gmpy2.mpfr(x)))
        got=fn(x)
        if bits(got)!=bits(expected): errors.append((name,bits(x),bits(got),bits(expected)))
    for key,v in legacy.items():
        if bits(fn(v[0]))!=bits(v[index]): legacy_errors.append((name,key))
    for label,f in [("candidate",fn),("native",getattr(math,name))]:
        t=time.perf_counter_ns()
        for x in xs:f(x)
        timings[name+"_"+label]=(time.perf_counter_ns()-t)/len(xs)
print(json.dumps(dict(status="FAIL" if errors or legacy_errors else "PASS",scope="standalone math only",inputs=len(xs),checks=2*len(xs),legacy_records=len(legacy),mpfr=gmpy2.mpfr_version(),errors=len(errors),first_errors=errors[:10],legacy_errors=legacy_errors,python_call_ns=timings)))
sys.exit(bool(errors or legacy_errors))
