"""Filter HakiOS logs without saving raw lines, identifiers or NSError userInfo."""
import argparse
from contextlib import ExitStack, contextmanager, nullcontext
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from cloud_events import EVENTS, classify_cloud

# DCError.h in the iOS 16.5 SDK. Only apply this mapping to the DeviceCheck domain.
CODES = ("unknownSystemFailure", "featureUnsupported", "invalidInput",
         "invalidKey", "serverUnavailable")
LIMIT = 65536
ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
PROBE = re.compile(r"\bS9DC/1 api=(app_attest|device_check) "
                   r"state=(supported|unsupported|missing|exception|timeout)\b")
APP_LOG = re.compile(r"\bS9DC/1 log=(ok|partial|unavailable|timeout)\b")
STAMP = re.compile(r"\b[0-9]{4}-[0-9]{2}-[0-9]{2}[ T][0-9]{2}:[0-9]{2}:[0-9]{2}"
                   r"(?:\.[0-9]{1,6})?(?:Z|[+-][0-9]{2}:?[0-9]{2})?\b")
DOMAIN = re.compile(r"\b(?:DCErrorDomain|com\.apple\.devicecheck\.error|DeviceCheck\.DCError)\b"
                    r"""["']?(?:\s*[,;:])?\s*(?:error\s+|["']?code["']?\s*[:=]\s*["']?)(-?[0-9]{1,9})\b""",
                    re.IGNORECASE | re.ASCII)
CONTEXT = re.compile(r"\b(?:devicecheckd?|dcerrordomain|dcappattestservice|app[ _-]?attest)\b",
                     re.IGNORECASE | re.ASCII)
FAILURE = re.compile(r"\b(?:fault|failure|failed|crash(?:ed)?|timed out|timeout|"
                     r"exited due to signal|exited with (?:(?:abnormal|exit) )?code[: ]+[1-9][0-9]*|"
                     r"error(?!\w|\s*[:=]\s*(?:0|nil|none|false)\b))\b",
                     re.IGNORECASE | re.ASCII)


def classify(line):
    """Allowlist output fields. Do not infer that the service works from a launchd notice."""
    match = PROBE.search(line)
    if match:
        return dict(event="support", api=match[1], state=match[2])
    match = APP_LOG.search(line)
    if match:
        return dict(event="app_log", state=match[1])
    match = DOMAIN.search(line)
    if match:
        code = int(match[1])
        return dict(event="dc_error", code=code,
                    name=CODES[code] if 0 <= code < len(CODES) else "unknownCode")
    cloud = classify_cloud(line, FAILURE)
    if cloud:
        return cloud
    if not CONTEXT.search(line):
        return None
    if FAILURE.search(line):
        return dict(event="related_failure")
    if re.search(r"\bdevicecheckd\b", line, re.I):
        if "service state: running" in line:
            return dict(event="daemon_running")
        if "Successfully spawned devicecheckd" in line:
            return dict(event="daemon_spawned")
    return None


def app_event(row):
    """Normalize the app's JSONL through the same allowlists as its console markers."""
    if not isinstance(row, dict):
        return None
    kind, api, state = (row.get(key) for key in ("event", "api", "state"))
    if not all(isinstance(v, str) and re.fullmatch(r"[a-z_]{1,32}", v)
               for v in (kind, api, state)):
        return None
    number = row.get("code")
    if number is not None and (type(number) is not int or not -(2**31) <= number < 2**31):
        return None
    suffix = "" if number is None else f" code={number}"
    if kind == "attest":
        # P11 chained probe: fixed stage/state labels, DCError codes only.
        if api not in ("generate", "attest", "assert", "result") or state not in (
                "ok", "error", "timeout", "unsupported", "missing", "exception", "passed"):
            return None
        entry = dict(event="attest_probe", stage=api, state=state)
        if number is not None:
            entry["code"] = number
            entry["name"] = CODES[number] if 0 <= number < len(CODES) else "unknownCode"
        return entry
    device = api in ("device_check", "app_attest")
    source = "S9DC/1" if device else "S9IC/1"
    if kind == "probe":
        return classify(f"{source} api={api} state={state}{suffix}")
    if kind == "sync":
        return classify(f"S9IC/1 sync={api} state={state}{suffix}")
    if api not in ("device_check", "cloudkit"):
        return None
    if kind == "log":
        return classify(f"{source} log={state}")
    if kind == "log_entry":
        if state == "fault":
            return classify("DeviceCheck fault" if device else "CloudKit fault")
        if state == "error" and number is not None:
            return classify(f"{'DC' if device else 'CK'}ErrorDomain Code={number}")
    return None


def decode_line(line):
    # Never echo arbitrary JSON, including user-supplied summary fields.
    if line.lstrip("\ufeff \t").startswith("{"):
        try:
            obj = json.loads(line.lstrip("\ufeff"))
        except (RecursionError, ValueError):
            return None
        if isinstance(obj, dict) and "event" in obj:
            entry = app_event(obj)
            stamp = obj.get("timestamp")
            if entry and isinstance(stamp, str) and STAMP.fullmatch(stamp):
                entry["timestamp"] = stamp
            return entry
    entry = classify(line)
    if entry:
        stamp = STAMP.search(line)
        if stamp:
            entry["timestamp"] = stamp[0]
    return entry


def collect(stream, output, source=None):
    totals = dict(support=0, app_log=0, dc_error=0, related_failure=0,
                  daemon_running=0, daemon_spawned=0, attest_probe=0)
    totals.update(dict.fromkeys(EVENTS, 0))
    summary = dict(event="summary", lines=0, oversized=0, counts=totals,
                   probes={}, logs={}, sync="not_observed", attest="not_observed")
    while True:
        chunk = stream.readline(LIMIT + 1)
        if not chunk:
            break
        summary["lines"] += 1
        if len(chunk) > LIMIT:
            summary["oversized"] += 1
            while chunk and not chunk.endswith(b"\n"):
                chunk = stream.readline(LIMIT + 1)
            continue
        line = ANSI.sub("", chunk.decode("utf-8", "replace"))
        entry = decode_line(line)
        if entry is None:
            continue
        entry["line"] = summary["lines"]
        if source is not None:
            entry["source"] = source
        kind = entry["event"]
        totals[kind] += 1
        if kind in ("support", "cloud_probe", "keychain_probe"):
            summary["probes"][entry["api"]] = entry["state"]
        elif kind in ("app_log", "cloud_log"):
            summary["logs"]["cloudkit" if kind == "cloud_log" else "device_check"] = entry["state"]
        elif kind == "cloud_sync":
            summary["sync"] = entry["state"] if entry["stage"] == "result" else "incomplete"
        elif kind == "attest_probe":
            summary["attest"] = entry["state"] if entry["stage"] == "result" else "incomplete"
        print(json.dumps(entry, separators=(",", ":")), file=output, flush=True)
    return summary


@contextmanager
def serial_input(port, seconds):
    script = Path(__file__).with_name("read-serial.ps1")
    cmd = ["powershell.exe", "-NoProfile", "-NonInteractive", "-File", str(script),
           "-Port", port, "-Seconds", str(seconds)]
    with subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE) as proc:
        try:
            yield proc.stdout
            if proc.wait() != 0:
                raise OSError("serial capture failed; discard the incomplete report")
        finally:
            if proc.poll() is None:
                proc.terminate()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--log", action="append", help="PuTTY, S9Check text or JSONL. Repeat for multiple files, '-' for stdin")
    source.add_argument("--port", help="Windows COM port, read only, 115200 8N1")
    parser.add_argument("--seconds", type=int, help="COM capture duration, 1..3600 (default 60)")
    parser.add_argument("-o", "--output", type=Path, help="new JSONL file, defaults to stdout")
    args = parser.parse_args()
    if args.port is not None:
        if os.name != "nt" or not re.fullmatch(r"COM[1-9][0-9]*", args.port.upper()):
            parser.error("--port requires Windows and a name like COM5")
        seconds = 60 if args.seconds is None else args.seconds
        if not 1 <= seconds <= 3600:
            parser.error("--seconds must be between 1 and 3600")
        source_ctx = serial_input(args.port.upper(), seconds)
    elif args.seconds is not None:
        parser.error("--seconds only applies to --port")
    if args.log and len(args.log) > 1 and "-" in args.log:
        parser.error("stdin can only be used as the sole input")
    with ExitStack() as files:
        if args.log is not None:
            sources = [nullcontext(sys.stdin.buffer if path == "-" else
                                   files.enter_context(open(path, "rb"))) for path in args.log]
        else:
            sources = [source_ctx]
        output = (files.enter_context(args.output.open("x", encoding="utf-8"))
                  if args.output else sys.stdout)
        results = []
        for index, item in enumerate(sources, 1):
            with item as stream:
                results.append(collect(stream, output, index if len(sources) > 1 else None))
        summary = results[0]
        if len(results) > 1:
            # Per-file state avoids inventing a single run from multiple captures.
            totals = {key: sum(r["counts"][key] for r in results) for key in summary["counts"]}
            summary = dict(event="summary", counts=totals, lines=sum(r["lines"] for r in results),
                           oversized=sum(r["oversized"] for r in results),
                           sources=[dict(source=i, **{k: v for k, v in row.items() if k != "event"})
                                    for i, row in enumerate(results, 1)])
        # The final summary is the success marker. Never emit it after a serial failure.
        print(json.dumps(summary, separators=(",", ":")), file=output)


if __name__ == "__main__":
    try:
        main()
    except OSError as exc:
        sys.exit(f"collect: {exc}")
