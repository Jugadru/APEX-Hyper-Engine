#!/usr/bin/env python3
"""Verify imported archive bytes against the owner-generated inventory.
For later evolution, require a separately reviewed changed-file manifest.
"""
import hashlib
import json
from pathlib import Path, PurePosixPath

root = Path(__file__).resolve().parents[1]
data = json.loads((root / "docs/ALPHA2_IMPORT_INVENTORY.json").read_text())
expected_sha = "dbb2759f637f702c2dcf6d2f914a325828651cb05e34a86152c9c2b833fdfd6b"
if data["archive_sha256"] != expected_sha or len(data["included"]) != 3134 or data["excluded"]:
    raise SystemExit("unexpected Alpha 2 inventory")
expected = {}
for item in data["included"]:
    p = PurePosixPath(item["path"])
    if p.is_absolute() or ".." in p.parts or str(p) in expected:
        raise SystemExit("invalid inventory path")
    expected[str(p)] = (item["bytes"], item["sha256"])
actual = {p.relative_to(root / "game").as_posix(): p for p in (root / "game").rglob("*") if p.is_file()}
changed = ["experimental/apex2/simulation_kernel.gd","scripts/track_3d.gd","experimental/apex2/vehicle_dynamics.gd","experimental/hyper/kernel.gd","experimental/apex2/vehicle_kernel_11.gd","experimental/hyper2/kernel.gd","experimental/hyper2/console.gd","tests/hyper2/test_manual_wet.gd","tests/hyper2/full_race.gd","experimental/hyper/traffic.gd","experimental/hyper2/career.gd","experimental/hyper2/view_3d.gd","tests/hyper2/test_career.gd","experimental/apex2/command_queue.gd","experimental/hyper/track_map.gd"]
added = ["experimental/hyper2/powertrain_22.gd","tests/hyper2/test_hyper22.gd","experimental/hyper2/dynamics_23.gd","tests/hyper2/test_hyper23.gd","experimental/hyper2/mega_30.gd","tests/hyper2/test_hyper30.gd","experimental/hyper2/energy_301.gd","tests/hyper2/test_energy301.gd","experimental/hyper2/geometry_302.gd","tests/hyper2/test_geometry302.gd","experimental/hyper2/wet_303.gd","tests/hyper2/test_wet303.gd","experimental/hyper2/tyres_304.gd","tests/hyper2/test_tyres304.gd","experimental/hyper2/racecraft_305.gd","tests/hyper2/test_racecraft305.gd","experimental/hyper2/race_control_306.gd","tests/hyper2/test_control306.gd","experimental/hyper2/pit_strategy_3061.gd","tests/hyper2/test_strategy3061.gd","experimental/hyper2/sector_control_3062.gd","tests/hyper2/test_sector3062.gd","experimental/hyper2/race_stewards_3063.gd","tests/hyper2/test_stewards3063.gd","experimental/hyper2/wet_racecraft_3064.gd","tests/hyper2/test_wet_racecraft3064.gd","experimental/hyper2/contact_3065.gd","tests/hyper2/test_contact3065.gd","experimental/hyper2/pit_topology_3065.gd","tests/hyper2/test_pit_topology3065.gd","data/pit_layout_3065.json","experimental/hyper2/pit_route_live_3065.gd","tests/hyper2/test_pit_route_live3065.gd","experimental/hyper2/contact_response_30651.gd","tests/hyper2/test_contact_response30651.gd","experimental/hyper2/contact_toi_30651.gd","tests/hyper2/test_contact_toi30651.gd","experimental/hyper2/contact_quantized_30651.gd","tests/hyper2/test_contact_quantized30651.gd","experimental/hyper2/contact_multi_30651.gd","tests/hyper2/test_contact_multi30651.gd","experimental/hyper2/contact_forced_30651.gd","tests/hyper2/test_contact_forced30651.gd","experimental/hyper2/contact_restitution_30651.gd","tests/hyper2/test_contact_restitution30651.gd","experimental/hyper2/contact_multibody_quantized_30651.gd","tests/hyper2/test_contact_multibody_quantized30651.gd","experimental/hyper2/contact_convergence_30651.gd","tests/hyper2/test_contact_convergence30651.gd","experimental/hyper2/contact_persistent_30651.gd","tests/hyper2/test_contact_persistent30651.gd","tests/hyper2/test_contact_motion_boundary30651.gd","experimental/hyper2/contact_live_30651.gd","tests/hyper2/test_live_contact30651.gd","experimental/hyper2/contact_planar_30651.gd","tests/hyper2/test_contact_planar30651.gd","experimental/hyper2/contact_planar_multi_30651.gd","tests/hyper2/test_contact_planar_multi30651.gd","experimental/hyper2/contact_planar_forced_30651.gd","tests/hyper2/test_contact_planar_forced30651.gd","experimental/hyper2/contact_planar_live_30651.gd","tests/hyper2/test_live_planar30651.gd","tests/hyper2/test_physical_preview30651.gd","experimental/hyper2/contact_rigid_sweep_30651.gd","experimental/hyper2/contact_compound_sweep_30651.gd","experimental/hyper2/contact_rotating_sweep_30651.gd","experimental/hyper2/contact_rotating_compound_30651.gd","experimental/hyper2/contact_triangle_sweep_30651.gd","experimental/hyper2/contact_triangle_angular_30651.gd","tests/hyper2/test_triangle_angular30651.gd","experimental/hyper2/contact_triangle_bvh_30651.gd","tests/hyper2/test_triangle_bvh30651.gd","experimental/hyper2/contact_triangle_refine_30651.gd","tests/hyper2/test_triangle_refine30651.gd"]
if not set(changed) <= set(expected) or set(added) & set(expected):
    raise SystemExit("invalid evolution allowlist")
if set(actual) != set(expected) | set(added):
    raise SystemExit("game file set differs from inventory")
for name, path in actual.items():
    if name in changed or name in added:
        if path.is_symlink(): raise SystemExit("symlink in changed source")
        continue
    if path.is_symlink() or (path.stat().st_size, hashlib.sha256(path.read_bytes()).hexdigest()) != expected[name]:
        raise SystemExit("game byte mismatch: " + name)
print("HYPER_EVOLUTION_INVENTORY_PASS unchanged=%d changed=%d added=%d" % (len(expected)-len(changed),len(changed),len(added)))
