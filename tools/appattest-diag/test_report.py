"""Report round trips use synthetic data, never a user's CloudKit container."""
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import collect

HERE = Path(__file__).resolve().parent
UTC = "2026-12-25T05:00:00Z"


def read_lines(*lines):
    data = b"".join(((json.dumps(x) if isinstance(x, dict) else x) + "\n").encode() for x in lines)
    output = io.StringIO()
    summary = collect.collect(io.BytesIO(data), output)
    return [json.loads(line) for line in output.getvalue().splitlines()], summary


class Reports(unittest.TestCase):
    def test_standalone_app(self):
        data = [
            dict(event="probe", api=name, state=state, timestamp=UTC)
            for name, state in (("app_attest", "unsupported"), ("device_check", "supported"),
                                ("cloudkit", "present"), ("drive", "indeterminate"),
                                ("cloud_account", "not_configured"), ("local_keychain", "passed"))
        ]
        for key in ("device_check", "cloudkit"):
            data.append(dict(event="log", api=key, state="ok", timestamp=UTC))
        data.append(dict(event="sync", api="result", state="not_configured", timestamp=UTC))
        data.append(dict(event="summary", schema="s9check/1", sync="passed", raw="FAKE"))
        rows, summary = read_lines(*data)
        self.assertEqual(len(rows), 9)
        self.assertEqual(len(summary["probes"]), 6)
        self.assertEqual(len(summary["logs"]), 2)
        self.assertEqual(summary["sync"], "not_configured")
        self.assertEqual(rows[-1]["timestamp"], UTC)
        self.assertNotIn("FAKE", json.dumps([rows, summary]))

    def test_console_and_jsonl_match(self):
        stages = [("account", "ok"), ("save", "ok"), ("fetch", "ok"),
                  ("delete", "ok"), ("verify", "absent"), ("result", "passed")]
        markers = [f"S9IC/1 sync={stage} state={state} utc={UTC}" for stage, state in stages]
        objects = [dict(event="sync", api=stage, state=state, timestamp=UTC) for stage, state in stages]
        self.assertEqual(read_lines(*markers), read_lines(*objects))
        rows, summary = read_lines(*markers)
        self.assertEqual(summary["counts"]["cloud_sync"], 6)
        self.assertEqual(summary["sync"], "passed")
        self.assertEqual(rows[-2]["state"], "absent")

    def test_partial_and_no_run(self):
        self.assertEqual(read_lines("service state: running")[1]["sync"], "not_observed")
        self.assertEqual(read_lines("S9IC/1 sync=result state=not_run")[1]["sync"], "not_run")
        self.assertEqual(read_lines("S9IC/1 sync=save state=ok")[1]["sync"], "incomplete")
        self.assertEqual(read_lines("S9IC/1 sync=save state=passed")[0], [])

    def test_cloudkit_codes_are_scoped(self):
        rows, end = read_lines("S9IC/1 sync=delete state=error code=6 details=FAKE",
                               "S9IC/1 sync=verify state=timeout",
                               "S9IC/1 sync=result state=cleanup_unconfirmed")
        self.assertEqual(rows[0]["name"], "serviceUnavailable")
        self.assertEqual(end["sync"], "cleanup_unconfirmed")
        self.assertNotIn("FAKE", json.dumps(rows))

    def test_log_entries(self):
        rows, end = read_lines(dict(event="log_entry", api="cloudkit", state="error", code=9),
                               dict(event="log_entry", api="device_check", state="error", code=1),
                               dict(event="log_entry", api="cloudkit", state="fault"))
        self.assertEqual([r["event"] for r in rows], ["cloud_error", "dc_error", "cloud_failure"])
        self.assertEqual(end["counts"]["cloud_failure"], 1)

    def test_drops_untrusted_fields(self):
        obj = dict(event="sync", api="fetch", state="mismatch")
        rows, end = read_lines(dict(obj, sample="FAKE", recordName="FAKE", timestamp="FAKE"),
                               dict(obj, api="FAKE"), dict(obj, state="FAKE"), dict(obj, code=True),
                               dict(obj, code="FAKE"), dict(obj, state="passed"),
                               dict(obj, api={"name": "FAKE"}), '{"event":bad json')
        self.assertEqual(rows, [dict(event="cloud_sync", stage="fetch", state="mismatch", line=1)])
        self.assertNotIn("FAKE", json.dumps([rows, end]))

    def test_multiple_files_keep_results_separate(self):
        with tempfile.TemporaryDirectory(dir=HERE) as tmp:
            left, right = Path(tmp) / "FAKE1.log", Path(tmp) / "FAKE2.jsonl"
            left.write_text("S9IC/1 sync=result state=not_configured\n", encoding="utf-8")
            right.write_text(json.dumps(dict(event="sync", api="save", state="ok")), encoding="utf-8")
            p = subprocess.run([sys.executable, HERE / "collect.py", "--log", left, "--log", right],
                               check=True, capture_output=True)
            self.assertNotIn(b"FAKE", p.stdout)
            a, b, end = [json.loads(line) for line in p.stdout.splitlines()]
            self.assertEqual((a["line"], b["line"], a["source"], b["source"]), (1, 1, 1, 2))
            self.assertEqual(end["counts"]["cloud_sync"], 2)
            self.assertEqual([s["sync"] for s in end["sources"]], ["not_configured", "incomplete"])
            self.assertNotIn("sync", end)


if __name__ == "__main__":
    unittest.main()
