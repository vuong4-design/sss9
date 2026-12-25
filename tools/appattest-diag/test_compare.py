"""Complete synthetic P8 exports. No device or Apple account is required."""
from collections import Counter
import io
import json
import os
from pathlib import Path
from zipfile import ZipFile
import subprocess
import sys
import tempfile
import unittest

import compare

HERE = Path(__file__).resolve().parent
T = "2026-12-25T12:00:00Z"
U = "2026-12-25T12:30:00Z"
PASS = (("account", "ok"), ("save", "ok"), ("fetch", "ok"),
        ("delete", "ok"), ("verify", "absent"))


def report(*, version="1.3", utc=T, probes=None, entries=(), log="ok",
           stages=(), result="not_configured", codes=None):
    states = dict(app_attest="unsupported", device_check="supported", cloudkit="present",
                  cloud_account="available" if stages else "not_configured",
                  drive="indeterminate", local_keychain="passed")
    states.update(probes or {})
    logs = dict(device_check=log, cloudkit=log)
    rows = []

    def add(kind, api, state, n=None):
        item = dict(event=kind, api=api, state=state, timestamp=utc)
        code = (codes or {}).get(f"{kind}.{api}", n)
        if code is not None:
            item.update(code=code)
        rows.append(item)

    for name, state in states.items():
        add("probe", name, state)
    for name, state in logs.items():
        add("log", name, state)
    for api, code in entries:
        add("log_entry", api, "fault" if code is None else "error", code)
    for api, state in stages:
        add("sync", api, state)
    add("sync", "result", result)
    counts = Counter(dict(probe=0, log=0, log_entry=0, sync=0))
    counts.update(row["event"] for row in rows)
    rows.append(dict(event="summary", schema="s9check/1", started=utc, exported=utc,
                     version=version, counts=counts, probes=states, logs=logs, sync=result))
    return rows


def encode(rows):
    return b"".join((json.dumps(row) + "\n").encode() for row in rows)


def read(rows):
    return compare.read_run(io.BytesIO(encode(rows)))


class CompareTests(unittest.TestCase):
    def changes(self, a, b):
        rows = compare.compare(read(a), read(b))
        self.assertEqual(rows[-1]["changed"], len(rows)-1)
        # With the host C harness enabled, check the iOS projection against
        # the Python comparator for every pair, including no-change cases.
        native = os.environ.get("S9_HISTORY_TEST")
        if native:
            lines = []
            for idx, items in enumerate((a, b)):
                for row in items[:-1]:
                    code = row.get("code", "")
                    lines.append(f"{idx} {row['event']}.{row['api']} {row['state']} {code}\n")
            p = subprocess.run([native, "--diff"], input="".join(lines), text=True,
                               capture_output=True, check=True)
            self.assertEqual(p.stdout.splitlines(), [v["field"] for v in rows[:-1]])
        return rows

    def test_ignore_version_time_and_order(self):
        a, b = report(version="1.2"), report(utc=U)
        b[:6] = reversed(b[:6])
        end, = self.changes(a, b)
        self.assertEqual(end, dict(event="summary", schema="s9check-diff/1",
                                  before=dict(started=T, version="1.2"), after=dict(started=U, version="1.3"),
                                  compared=9, changed=0, unchanged=9))

    def test_two_probe_changes(self):
        a = report(probes=dict(drive="detected"))
        b = report(probes=dict(app_attest="supported"))
        m, n, end = self.changes(a, b)
        self.assertEqual((m["field"], m["before"]["state"], m["after"]["state"]),
                         ("probe.app_attest", "unsupported", "supported"))
        self.assertEqual((n["field"], end["unchanged"]), ("probe.drive", 7))

    def test_error_code_change_and_zero(self):
        def key(n):
            return report(probes=dict(local_keychain="add_failed"), codes={"probe.local_keychain": n})
        row, _ = self.changes(key(-34018), key(-25308))
        self.assertEqual(row["before"]["code"], -34018)
        row, _ = self.changes(key(None), key(0))
        self.assertNotIn("code", row["before"])
        self.assertEqual(row["after"]["code"], 0)

    def test_logs_are_multisets_by_domain(self):
        codes = [("cloudkit", 9), ("device_check", None), ("cloudkit", 1), ("device_check", 0)]
        a = report(entries=codes)
        self.assertEqual(len(self.changes(a, report(entries=reversed(codes)))), 1)
        row, _ = self.changes(a, report(entries=codes + [("cloudkit", 9)]))
        self.assertEqual(row["after"], dict(state="ok", codes=[1, 9, 9], faults=0))
        row, _ = self.changes(a, report(entries=codes + [("device_check", None)]))
        self.assertEqual(row["after"]["faults"], 2)
        self.assertEqual(self.changes(a, report(entries=codes, log="partial"))[-1]["changed"], 2)

    def test_p7_new_and_missing_stages(self):
        a = report(probes=dict(cloud_account="available"), result="not_run")
        b = report(stages=PASS, result="passed")
        rows = self.changes(a, b)
        self.assertEqual(rows[-1]["compared"], 14)
        self.assertEqual(rows[-1]["changed"], 6)
        self.assertIsNone(rows[-2]["before"])
        self.assertIsNone(self.changes(b, a)[-2]["after"])

    def test_p7_outcomes(self):
        full = report(stages=PASS, result="passed")
        for stages, outcome in [
                ((("account", "blocked"),), "blocked"),
                ((("account", "timeout"),), "account_timeout"),
                (PASS[:1] + (("save", "error"),), "save_failed"),
                (PASS[:1] + (("save", "timeout"),), "save_unconfirmed"),
                (PASS[:2] + (("fetch", "error"),) + PASS[3:], "fetch_failed"),
                (PASS[:2] + (("fetch", "mismatch"),) + PASS[3:], "mismatch"),
                (PASS[:2] + (("fetch", "timeout"),) + PASS[3:], "fetch_timeout"),
                (PASS[:3] + (("delete", "error"),) + PASS[4:], "delete_unconfirmed"),
                (PASS[:4] + (("verify", "timeout"),), "cleanup_unconfirmed")]:
            with self.subTest(outcome=outcome):
                rows = self.changes(full, report(stages=stages, result=outcome))
                self.assertEqual(rows[0]["after"]["state"], outcome)
        fail = PASS[:1] + (("save", "error"),)
        a, b = [report(stages=fail, result="save_failed", codes={"sync.save": n}) for n in (6, 9)]
        row, _ = self.changes(a, b)
        self.assertEqual(row["field"], "sync.save")

    def test_reject_inconsistent_or_mixed_runs(self):
        a = report()
        for bad in (a[:8], a[1:], a+a, [a[0]]+a, a[:-1]+[dict(a[-1], sync="passed")],
                    a[:-1]+[dict(a[-1], counts=dict(a[-1]["counts"], sync=True))],
                    a[:-1]+[dict(a[-1], schema="s9check-diff/1")],
                    report(stages=PASS[:-1], result="passed"), report(result="passed"),
                    report(stages=PASS, result="blocked"), report(stages=PASS[1:], result="passed")):
            with self.assertRaises(ValueError):
                read(bad)

    def test_bounds_malformed_and_duplicate_keys(self):
        good = encode(report())
        for data in (b"", b"{", good+b"\xff", good+b" "*65536, good.replace(b'{"event":', b'{"event":1,"event":', 1),
                     encode(report(entries=[("cloudkit", 1)] * 33))):
            with self.assertRaises(ValueError):
                compare.read_run(io.BytesIO(data))
        rows = report(entries=[("cloudkit", 1)] * 32)
        self.assertEqual(len(read(rows)[1]["log.cloudkit"]["codes"]), 32)
        self.assertEqual(compare.read_run(io.BytesIO(b"\xef\xbb\xbf" + good.replace(b"\n", b"\r\n"))), read(report()))

    def test_bad_types_and_private_values(self):
        for code in (True, "FAKE", -2147483649, 2147483648, 9.5, [4]):
            with self.assertRaises(ValueError):
                read(report(entries=[("cloudkit", code)]))
        for key, value in (("started", "FAKE"), ("started", "2026-02-30T02:22:00Z"),
                           ("version", "FAKE"), ("probes", ["FAKE"])):
            items = report()
            items[-1][key] = value
            with self.assertRaises(ValueError):
                read(items)
        dirty = report()
        for row in dirty:
            row.update(sample="FAKE", secret="FAKE", userInfo="FAKE")
        self.assertNotIn("FAKE", json.dumps(self.changes(dirty, report())))

    @unittest.skipUnless((HERE / "build" / "S9Check-compare-v1.3.pyz").exists(), "build the Python zipapp")
    def test_portable_comparator(self):
        tool = HERE / "build" / "S9Check-compare-v1.3.pyz"
        with ZipFile(tool) as archive:
            self.assertIsNone(archive.testzip())
            self.assertEqual(sorted(archive.namelist()), ["__main__.py", "cloud_events.py"])
        with tempfile.TemporaryDirectory(dir=HERE) as tmp:
            a, b = Path(tmp)/"a", Path(tmp)/"b"
            a.write_bytes(encode(report(version="1.2")))
            b.write_bytes(encode(report(stages=PASS, result="passed", utc=U)))
            p = subprocess.run([sys.executable, "-I", tool, a, b], cwd=tmp, check=True, capture_output=True)
            result = [json.loads(line) for line in p.stdout.splitlines()]
            self.assertEqual(result, self.changes(report(version="1.2"), report(stages=PASS, result="passed", utc=U)))

    def test_cli_output_is_exclusive_and_does_not_echo_files(self):
        with tempfile.TemporaryDirectory(dir=HERE) as tmp:
            a, b, out = [Path(tmp) / name for name in ("FAKE-a", "FAKE-b", "diff.jsonl")]
            a.write_bytes(encode(report(version="1.2")))
            b.write_bytes(encode(report(utc=U, probes=dict(local_keychain="add_failed"),
                                        codes={"probe.local_keychain": -34018})))
            cmd = [sys.executable, str(HERE / "compare.py"), a, b]
            stdout = subprocess.run(cmd, capture_output=True, check=True).stdout
            self.assertNotIn(b"FAKE", stdout)
            self.assertEqual(json.loads(stdout.splitlines()[-1])["changed"], 1)
            subprocess.run([*cmd, "-o", out], check=True)
            saved = out.read_bytes()
            self.assertEqual(stdout.splitlines(), saved.splitlines())
            self.assertNotEqual(subprocess.run([*cmd, "-o", out], capture_output=True).returncode, 0)
            self.assertEqual(out.read_bytes(), saved)
            b.write_bytes(b'{"token":"FAKE"}')
            p = subprocess.run([*cmd, "-o", Path(tmp)/"bad"], capture_output=True)
            self.assertNotEqual(p.returncode, 0)
            self.assertNotIn(b"FAKE", p.stderr + p.stdout)
            self.assertFalse((Path(tmp)/"bad").exists())


if __name__ == "__main__":
    unittest.main()
