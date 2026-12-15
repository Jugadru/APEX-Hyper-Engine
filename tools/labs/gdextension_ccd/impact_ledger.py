"""IMPACT-01: deterministic read-only consumer of actual committed planar events.
No Jolt substitution, damage calibration, or authority over sporting state.
Energy is accounted per simultaneous event, not allocated to individual parts.
"""
import hashlib
import json
import math
import sys
from pathlib import Path

TE=1e-12
VE=1e-6 # existing trace velocity tolerance, mm/s
ENERGY_TOL=1e-5 # existing forced planar impact balance, J
DT=.2

def canonical(value):
    return json.dumps(value,sort_keys=True,separators=(",",":"),allow_nan=False).encode()

def finite(value):
    assert isinstance(value,(int,float)) and not isinstance(value,bool) and math.isfinite(value)
    return float(value)

def consume(source,geometry):
    assert source["schema"]==1
    assert [x["weather"] for x in source["climates"]]==["dry","wet"]
    events=[];pairs=[];ticks=0;max_dv=0.;max_energy=0.
    for climate in source["climates"]:
        weather=climate["weather"];ordinal=0
        assert [x["index"] for x in climate["ticks"]]==list(range(30))
        for tick in climate["ticks"]:
            ticks+=1;h=tick["trace"]
            assert h["motion_schema"]==1 and len(h["actors"])==24
            assert isinstance(tick["sporting_hash"],str) and len(tick["sporting_hash"])>0
            actors=h["actors"]
            mass={k:finite(a["maneuver_budget"]["mass_kg"]) for k,a in actors.items()}
            assert all(v>0 for v in mass.values())
            v={k:[finite(a["start_speed_mm_s"]),finite(a["start_vy_mm_s"])] for k,a in actors.items()}
            eidx=0
            def apply_event(e):
                nonlocal ordinal,max_energy
                t=finite(e["time_s"])
                assert 0<=t<=DT and e["status"]=="PASS"
                before={k:list(a) for k,a in v.items()}
                net={k:[0.,0.] for k in actors}
                refs=[]
                for impulse in e["impulses"]:
                    a,b=str(int(impulse["a_id"])),str(int(impulse["b_id"]))
                    assert a in actors and b in actors and a!=b
                    axis=impulse["axis"];assert axis in ("vx_mm_s","vy_mm_s")
                    j=0 if axis=="vx_mm_s" else 1
                    n=finite(impulse["normal"]);magnitude=finite(impulse["impulse_ns"])
                    assert abs(n)==1 and magnitude>0
                    net[a][j]-=n*magnitude;net[b][j]+=n*magnitude
                    pre=finite(impulse["pre_normal_mm_s"])*.001
                    post=finite(impulse["post_normal_mm_s"])*.001
                    ordinal+=1
                    key=dict(weather=weather,index=ordinal,tick=tick["index"],event_time_s=t,
                             a_id=int(a),b_id=int(b),axis=axis)
                    assert ordinal<=len(geometry[weather])
                    witness=geometry[weather][ordinal-1]
                    assert all(key[k]==witness[k] for k in key if k!="event_time_s")
                    assert abs(t-witness["event_time_s"])<=TE
                    record=dict(key,impulse_ns=magnitude,normal=n,pre_normal_m_s=pre,post_normal_m_s=post,
                                source_hash=tick["sporting_hash"],mass_a_kg=mass[a],mass_b_kg=mass[b],
                                geometry_audit="original mesh probe; no region attribution")
                    pairs.append(record);refs.append(ordinal)
                walls=[]
                for impulse in e.get("wall_impulses",[]):
                    k=str(int(impulse["id"]));assert k in actors
                    impulse_ns=finite(impulse["impulse_ns"]);net[k][1]+=impulse_ns
                    walls.append(dict(id=int(k),impulse_ns=impulse_ns))
                assert refs or walls
                for k in actors:
                    for j in (0,1):v[k][j]+=net[k][j]*1000./mass[k]
                # Stable kinetic difference: subtract velocities before
                # multiplying rather than subtracting two large energies.
                loss=math.fsum(.5*mass[k]*(before[k][j]-v[k][j])*(before[k][j]+v[k][j])*1e-6
                              for k in actors for j in (0,1))
                reported=finite(e["dissipated_j"])
                err=abs(loss-reported);max_energy=max(max_energy,err)
                assert reported>=-1e-6 and err<=ENERGY_TOL,(weather,tick["index"],loss,reported)
                events.append(dict(weather=weather,tick=tick["index"],event_index=eidx,time_s=t,
                                   pair_indices=refs,walls=walls,group_dissipated_j=reported,
                                   actor_impulses_ns=[dict(id=int(k),x=net[k][0],y=net[k][1]) for k in sorted(net,key=int) if any(net[k])]))
            elapsed=0.
            for segment in h["intervals"]:
                start,end=finite(segment["start_s"]),finite(segment["end_s"])
                assert start==elapsed and start<end<=DT
                while eidx<len(h["events"]) and abs(finite(h["events"][eidx]["time_s"])-start)<=TE:
                    apply_event(h["events"][eidx]);eidx+=1
                assert eidx==len(h["events"]) or finite(h["events"][eidx]["time_s"])>=end-TE
                assert set(segment["motion"])==set(actors)
                for k,m in segment["motion"].items():
                    for j,(vel,acc) in enumerate((("vx_mm_s","ax_mm_s2"),("vy_mm_s","ay_mm_s2"))):
                        actual=finite(m[vel]);err=abs(v[k][j]-actual);max_dv=max(max_dv,err)
                        assert err<=VE,(weather,tick["index"],k,err)
                        v[k][j]=actual+finite(m[acc])*(end-start)
                elapsed=end
            assert elapsed==DT
            while eidx<len(h["events"]) and abs(finite(h["events"][eidx]["time_s"])-DT)<=TE:
                apply_event(h["events"][eidx]);eidx+=1
            assert eidx==len(h["events"])
            for k,a in actors.items():
                for j,key in enumerate(("speed_mm_s","vy_mm_s")):
                    err=abs(v[k][j]-finite(a[key]));max_dv=max(max_dv,err)
                    assert err<=VE
        assert ordinal==len(geometry[weather])
    assert ticks==60 and len(pairs)==37
    return dict(schema=1,scope="read-only committed impact ledger; regional damage not inferred",
                ticks=ticks,pairs=pairs,events=events,max_velocity_trace_error_mm_s=max_dv,
                max_event_energy_error_j=max_energy)

def main():
    source=Path(sys.argv[1]);log=Path(sys.argv[2]);out=Path(sys.argv[3])
    geometry={"dry":[],"wet":[]}
    prefix="HYPER30651_FULL_INTERVAL_PROBE "
    for line in log.read_text().splitlines():
        if line.startswith(prefix):
            row=json.loads(line[len(prefix):]);r=row["report"]
            assert r["valid"] is True
            geometry[row["weather"]].append(dict(weather=row["weather"],**{k:r[k] for k in ("index","tick","event_time_s","a_id","b_id","axis")}))
    assert [len(geometry[k]) for k in ("dry","wet")]==[19,18]
    raw=source.read_bytes();parsed=json.loads(raw)
    ledger=consume(parsed,geometry)
    data=canonical(ledger)
    assert canonical(consume(json.loads(raw),geometry))==data
    assert canonical(json.loads(data))==data
    assert source.read_bytes()==raw
    # Adversarial provenance rejection: a changed vehicle ID and missing
    # event must not silently produce a consumable ledger.
    for mutate in ("id","missing"):
        bad=json.loads(raw)
        group=next(e for c in bad["climates"] for t in c["ticks"] for e in t["trace"]["events"] if e["impulses"])
        if mutate=="id":group["impulses"][0]["a_id"]=-999
        else:group["impulses"].pop(0)
        try:consume(bad,geometry)
        except (AssertionError,KeyError):pass
        else:raise AssertionError("malformed provenance accepted")
    out.write_bytes(data+b"\n")
    report=dict(status="PASS",ticks=60,pair_impulses=37,dry=19,wet=18,
                event_groups=len(ledger["events"]),source_sha256=hashlib.sha256(raw).hexdigest(),
                ledger_sha256=hashlib.sha256(data).hexdigest(),source_unchanged=True,repeat=True,
                geometry_identity=True,invalid_inputs=2,
                max_velocity_trace_error_mm_s=ledger["max_velocity_trace_error_mm_s"],
                max_event_energy_error_j=ledger["max_event_energy_error_j"])
    out.with_name("impact-result.json").write_text(json.dumps(report,indent=2)+"\n")
    print("APEX_IMPACT_LEDGER "+json.dumps(report),flush=True)
if __name__=="__main__":main()
