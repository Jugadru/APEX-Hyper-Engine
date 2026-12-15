"""Audit a real Tracy capture and matching uninstrumented Godot workload."""
import csv
import hashlib
import json
import math
import statistics
import sys
from collections import defaultdict
from pathlib import Path

def stats(values):
    assert values and all(isinstance(x,int) and x>=0 for x in values)
    data=sorted(values)
    return dict(n=len(data),median=statistics.median(data),
                p95=data[math.ceil(.95*len(data))-1],
                p99=data[math.ceil(.99*len(data))-1],
                minimum=data[0],maximum=data[-1])

def workload(path,traced,oracle):
    lines=path.read_text().splitlines()
    assert not any("SCRIPT ERROR:" in x or "Parse Error:" in x or x.startswith("ERROR:") or "APEX_TRACY_FAIL" in x for x in lines)
    rows=[json.loads(x.split(" ",1)[1]) for x in lines if x.startswith("APEX_TRACY_CASE ")]
    summaries=[json.loads(x.split(" ",1)[1]) for x in lines if x.startswith("APEX_TRACY_WORKLOAD ")]
    assert len(rows)==2 and len(summaries)==1
    assert all(summaries[0][k]==v for k,v in dict(status="PASS",traced=traced,cases=2,repeats_per_case=32,pairs=35593600,pages=8736,instances=24,triangles=694272).items()),summaries
    result={}
    for row,ref in zip(rows,oracle["reports"]):
        assert row["name"]==ref["name"] and row["pairs"]==ref["triangle_pairs"] and row["repeats"]==32
        for key in ("begin_us","paged_validation_us"):
            assert len(row[key])==32 and all(isinstance(x,int) and x>=0 for x in row[key])
        result[row["name"]]={key:stats(row[key]) for key in ("begin_us","paged_validation_us")}
    return result

def main():
    import os
    root=Path(sys.argv[1])
    oracle=json.loads((Path(os.environ["APEX_GRID_FIXTURE"])/"oracle.json").read_text())
    assert oracle["status"]=="PASS" and oracle["instances"]==24
    baseline=workload(root/"tracy-baseline.log",False,oracle)
    traced=workload(root/"tracy-workload.log",True,oracle)
    events=defaultdict(list)
    with (root/"tracy-events.csv").open(newline="") as stream:
        reader=csv.DictReader(stream)
        assert set(reader.fieldnames or [])=={"name","src_file","src_line","ns_since_start","exec_time_ns","thread"}
        for row in reader:
            duration=int(row["exec_time_ns"])
            assert duration>=0 and int(row["src_line"])>0 and row["thread"]
            events[row["name"]].append(duration)
    counts={"APEX/BufferBegin":64,"APEX/GridSearch":64,"APEX/TLAS":64,
            "APEX/DescendantSearch":448,"APEX/Append":448,"APEX/SortAccounting":64,
            "APEX/BufferPage":8736,"APEX/FleetUpdate":1}
    assert set(events)==set(counts),(set(events),set(counts))
    for name,n in counts.items():
        assert len(events[name])==n,(name,len(events[name]),n)
        assert max(events[name])>0,name
    trace=root/"grid.tracy"
    assert trace.stat().st_size>0
    report=dict(status="PASS",scope="actual instrumented Godot grid, controlled serial workload; not physical race",
                trace_bytes=trace.stat().st_size,trace_sha256=hashlib.sha256(trace.read_bytes()).hexdigest(),
                counts=counts,events=sum(counts.values()),zone_ns={k:stats(v) for k,v in events.items()},
                baseline_us=baseline,traced_us=traced,percentile_method="nearest rank; 32 samples per layout; p99 is maximum",
                candidate_comparisons_per_mode=35593600,page_comparisons_per_mode=8736)
    (root/"tracy-result.json").write_text(json.dumps(report,indent=2)+"\n")
    print("APEX_TRACY_RESULT "+json.dumps(report),flush=True)
if __name__=="__main__":main()
