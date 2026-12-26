from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import collect

HERE = Path(__file__).resolve().parent


def scan(data):
    output = io.StringIO()
    summary = collect.collect(io.BytesIO(data), output)
    return [json.loads(line) for line in output.getvalue().splitlines()], summary


class LogTests(unittest.TestCase):
    def test_getters_are_independent_and_not_errors(self):
        for api in ("device_check", "app_attest"):
            for state in ("supported", "unsupported", "timeout", "exception", "missing"):
                data = f"S9DC/1 api={api} state={state} utc=2026-12-25T07:00:00Z\r\n"
                events, result = scan(data.encode())
                self.assertEqual(events, [dict(event="support", api=api, state=state,
                                               line=1, timestamp="2026-12-25T07:00:00Z")])
                self.assertEqual(result["counts"]["dc_error"], 0)

    def test_attest_probe_stages_and_codes(self):
        rows = [dict(event="attest", api="generate", state="error", code=1),
                dict(event="attest", api="result", state="error"),
                dict(event="attest", api="assert", state="bogus"),
                dict(event="attest", api="generate", state="error", code="x")]
        data = "".join(json.dumps(r) + "\n" for r in rows).encode()
        events, result = scan(data)
        self.assertEqual(events[0], dict(event="attest_probe", stage="generate", state="error",
                                         code=1, name="featureUnsupported", line=1))
        self.assertEqual(result["counts"]["attest_probe"], 2)
        self.assertEqual(result["attest"], "error")
        self.assertNotIn("keyId", json.dumps(events))

    def test_log_access_is_not_a_devicecheck_error(self):
        for state in ("ok", "partial", "unavailable", "timeout"):
            self.assertEqual(collect.classify("S9DC/1 log=" + state),
                             dict(event="app_log", state=state))

    def test_launched_does_not_mean_supported(self):
        lines = (b"launchd|2026-12-24 11:33:31.825255 (com.apple.devicecheckd) "
                 b"<Notice>: service state: running\r\n"
                 b"Successfully spawned devicecheckd[228] because ipc (mach)\n"
                 b"devicecheckd error=0 code=0\n"
                 b"com.apple.devicecheckd.plist\n"
                 b"devicecheckd exited with code 0\n")
        events, result = scan(lines)
        self.assertEqual([e["event"] for e in events], ["daemon_running", "daemon_spawned"])
        self.assertEqual(result["counts"]["support"], 0)
        self.assertEqual(events[0]["timestamp"], "2026-12-24 11:33:31.825255")

    def test_sdk_codes_and_unknowns(self):
        expected = ["unknownSystemFailure", "featureUnsupported", "invalidInput",
                    "invalidKey", "serverUnavailable"]
        for domain in ("DCErrorDomain", "com.apple.devicecheck.error"):
            for code, label in enumerate(expected):
                text = f"Error Domain={domain} Code={code} userInfo=private"
                self.assertEqual(collect.classify(text), dict(event="dc_error", code=code, name=label))
        for code in (-10, 23):
            self.assertEqual(collect.classify(f"(DeviceCheck.DCError error {code}.)"),
                             dict(event="dc_error", code=code, name="unknownCode"))

    def test_other_domains_and_service_errors(self):
        self.assertIsNone(collect.classify("other process Error Domain=NSURLErrorDomain Code=1"))
        for line in ("devicecheckd <Error>: transport failed", "S9DC/1 DeviceCheck fault",
                     "DeviceCheck Error Domain=NSURLErrorDomain Code=1",
                     "devicecheckd exited due to signal 9",
                     "DCAppAttestService request timed out"):
            self.assertEqual(collect.classify(line), dict(event="related_failure"))
        self.assertIsNone(collect.classify("S9DC/1 api=device_check state=unknown"))

    def test_private_fields_ansi_and_malformed_input(self):
        events, result = scan(b"\xffsecret=FAKE\n\x1b[31mError Domain=DCErrorDomain Code=2\x1b[0m "
                              b"keyId=FAKE userInfo=(FAKE) https://private/FAKE\n"
                              b"DeviceCheck fault device=FAKE")
        self.assertEqual(len(events), 2)
        self.assertNotIn("FAKE", json.dumps([events, result]))
        self.assertEqual(events[0], dict(event="dc_error", code=2, name="invalidInput", line=2))

    def test_json_style_domain_and_spaces(self):
        event = collect.classify('{"domain":"com.apple.devicecheck.error", "code":4}')
        self.assertEqual(event, dict(event="dc_error", code=4, name="serverUnavailable"))
        self.assertIsNone(collect.classify("DCErrorDomain" + " " * 60000 + "unrelated"))

    def test_oversized_input_cannot_forge_a_second_record(self):
        events, result = scan(b"x" * (collect.LIMIT * 2) + b" DCErrorDomain Code=2\nDeviceCheck fault\n")
        self.assertEqual(events, [dict(event="related_failure", line=2)])
        self.assertEqual((result["oversized"], result["lines"]), (1, 2))

    def test_stdin_and_summary(self):
        result = subprocess.run([sys.executable, HERE / "collect.py", "--log", "-"],
                                input=b"S9DC/1 log=ok\nS9DC/1 DCErrorDomain Code=1\n",
                                capture_output=True, check=True)
        report = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual([e["event"] for e in report], ["app_log", "dc_error", "summary"])
        self.assertEqual(report[-1]["counts"]["dc_error"], 1)

    def test_output_exclusive(self):
        with tempfile.TemporaryDirectory(dir=HERE) as folder:
            src = Path(folder) / "test.log"
            dst = Path(folder) / "result.jsonl"
            src.write_bytes(b"devicecheckd <Fault> secret=FAKE")
            cmd = [sys.executable, HERE / "collect.py", "--log", src, "-o", dst]
            subprocess.run(cmd, capture_output=True, check=True)
            before = dst.read_bytes()
            self.assertNotIn(b"FAKE", before)
            self.assertNotEqual(subprocess.run(cmd, capture_output=True).returncode, 0)
            self.assertEqual(before, dst.read_bytes())
            self.assertEqual(src.read_bytes(), b"devicecheckd <Fault> secret=FAKE")

    def test_failed_serial_capture_has_no_summary(self):
        with patch("collect.subprocess.Popen") as process:
            child = process.return_value.__enter__.return_value
            child.stdout = io.BytesIO(b"DeviceCheck fault\n")
            child.wait.return_value = 1
            result = io.StringIO()
            with patch.object(sys, "argv", ["collect.py", "--port", "COM5"]), \
                 patch.object(collect, "os") as system, redirect_stdout(result):
                system.name = "nt"
                with self.assertRaises(OSError):
                    collect.main()
            self.assertEqual(json.loads(result.getvalue())["event"], "related_failure")
            self.assertEqual(process.call_args.kwargs["stdin"], subprocess.DEVNULL)


if __name__ == "__main__":
    unittest.main()
