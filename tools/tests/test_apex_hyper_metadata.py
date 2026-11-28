import hashlib
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location(
    "apex_hyper_metadata", Path(__file__).resolve().parents[1] / "apex_hyper_metadata.py"
)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

SHA = "a" * 40
HEADER = b"Godot Engine v4.7.2.stable.official.ed1daf0bf - https://godotengine.org\n"
GOOD = HEADER + b"\nHYPER22_LONGITUDINAL_PASS checks=24\n"

class MetadataTests(unittest.TestCase):
    def test_valid_evidence(self):
        out = mod.metadata(GOOD, SHA)
        self.assertEqual(out["candidate_sha"], SHA)
        self.assertEqual(out["native_checks"], 24)
        self.assertEqual(out["native_log_sha256"], hashlib.sha256(GOOD).hexdigest())
        self.assertEqual(out["status"], "PASS")
        self.assertFalse(out["full_gp_validated"])

    def test_missing_marker(self):
        with self.assertRaises(ValueError):
            mod.metadata(HEADER, SHA)

    def test_insufficient_or_duplicate_checks(self):
        for log in (GOOD.replace(b"checks=24", b"checks=23"), GOOD + GOOD):
            with self.subTest(log=log), self.assertRaises(ValueError):
                mod.metadata(log, SHA)

    def test_native_errors_rejected(self):
        for marker in (b"ERROR: failure", b"SCRIPT ERROR: failure", b"Parse Error: failure", b"HYPER22_FAIL fixture"):
            with self.subTest(marker=marker), self.assertRaises(ValueError):
                mod.metadata(GOOD + marker + b"\n", SHA)

    def test_missing_engine_or_bad_commit(self):
        with self.assertRaises(ValueError):
            mod.metadata(b"HYPER22_LONGITUDINAL_PASS checks=24\n", SHA)
        with self.assertRaises(ValueError):
            mod.metadata(GOOD, "unknown")
