#!/usr/bin/env python3
"""Generate evidence from the isolated Hyper 2.2 native laboratory, never a GP."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

PASS = re.compile(r"^HYPER22_LONGITUDINAL_PASS checks=([0-9]+)$", re.MULTILINE)
ERROR = re.compile(r"^\s*(?:SCRIPT ERROR:|Parse Error:|ERROR:|HYPER22_FAIL\b)|HYPER22_FAIL\b", re.MULTILINE)
ENGINE = re.compile(r"^Godot Engine v(\S+)", re.MULTILINE)

def metadata(raw: bytes, commit: str) -> dict:
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("invalid checkout SHA")
    log = raw.decode("utf-8")
    if ERROR.search(log):
        raise ValueError("native laboratory reported errors")
    checks = PASS.findall(log)
    if len(checks) != 1 or int(checks[0]) < 24:
        raise ValueError("missing, duplicate or insufficient native PASS evidence")
    versions = ENGINE.findall(log)
    if len(versions) != 1:
        raise ValueError("missing or ambiguous native engine version")
    return {
        "schema_version": 1,
        "status": "PASS",
        "scope": "isolated_longitudinal_lab",
        "full_gp_validated": False,
        "candidate_sha": commit,
        "godot_version": versions[0],
        "native_checks": int(checks[0]),
        "native_log_sha256": hashlib.sha256(raw).hexdigest(),
    }

def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native-log", type=Path, required=True)
    args = parser.parse_args()
    try:
        commit = subprocess.check_output(
            ["git", "rev-parse", "HEAD"], cwd=Path(__file__).resolve().parents[1],
            text=True,
        ).strip()
        report = metadata(args.native_log.read_bytes(), commit)
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"Hyper metadata rejected: {exc}", file=sys.stderr)
        return 1
    print(json.dumps(report, sort_keys=True, allow_nan=False))
    return 0

if __name__ == "__main__":
    sys.exit(main())
