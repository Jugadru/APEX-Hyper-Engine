"""Strict cross-platform comparison; no tolerance or silent libm exception."""
import json,sys
from pathlib import Path
root=Path(sys.argv[1])
labels=("linux-x64-gcc","linux-x64-clang","linux-arm","windows-msvc","macos-arm")
reports={k:json.loads((root/("gal-platform-"+k)/"report.json").read_text()) for k in labels}
ref=reports[labels[0]]
errors=[]
def compare(label,where,a,b):
    if a!=b:errors.append(dict(platform=label,location=where,reference=a,candidate=b))
for label,r in reports.items():
    if r["status"]!="PASS" or r["label"]!=label or len(r["grids"])!=16:raise RuntimeError("platform inventory "+label)
    for k in ("translation_hash","directed_hash"):compare(label,k,ref["directed"][k],r["directed"][k])
    for x,y in zip(ref["grids"],r["grids"]):
        key=f'{x["inventory"]["profile"]}/{x["inventory"]["vehicles"]}'
        compare(label,key+"/inventory",x["inventory"],y["inventory"])
        for a,b in zip(x["oracle"],y["oracle"]):
            for k in ("box_hash","id_hash","hits","checks"):compare(label,key+f'/round/{a["round"]}/'+k,a[k],b[k])
        if len(y["oracle"])!=101:raise RuntimeError("oracle inventory")
out=dict(status="PASS" if not errors else "FAIL",platforms=list(labels),timed_queries=sum(r["timed_queries"] for r in reports.values()),directed_comparisons=sum(r["directed"]["comparisons"] for r in reports.values()),cross_host_mismatches=len(errors),differences=errors,physical_gpu="NOT_RUN",promotion="BLOCKED")
(root/"cross-platform.json").write_text(json.dumps(out,indent=2))
print("GAL_14 "+json.dumps({k:v for k,v in out.items() if k!="differences"}))
if errors:
    print(json.dumps(errors[:8],indent=2))
    sys.exit(1)
