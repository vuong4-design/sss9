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
                     r"exited due to signal|exited with (?:exit )?code[: ]+[1-9][0-9]*|"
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


def collect(stream, output):
    totals = dict(support=0, app_log=0, dc_error=0, related_failure=0,
                  daemon_running=0, daemon_spawned=0)
    totals.update(dict.fromkeys(EVENTS, 0))
    summary = dict(event="summary", lines=0, oversized=0, counts=totals)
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
        entry = classify(line)
        if entry is None:
            continue
        entry["line"] = summary["lines"]
        stamp = STAMP.search(line)
        if stamp:
            entry["timestamp"] = stamp[0]
        totals[entry["event"]] += 1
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
    source.add_argument("--log", help="UTF-8 PuTTY log or copied S9Check report, '-' for stdin")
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
    with ExitStack() as files:
        if args.log is not None:
            raw = sys.stdin.buffer if args.log == "-" else files.enter_context(open(args.log, "rb"))
            source_ctx = nullcontext(raw)
        output = (files.enter_context(args.output.open("x", encoding="utf-8"))
                  if args.output else sys.stdout)
        with source_ctx as stream:
            summary = collect(stream, output)
        # The final summary is the success marker. Never emit it after a serial failure.
        print(json.dumps(summary, separators=(",", ":")), file=output)


if __name__ == "__main__":
    try:
        main()
    except OSError as exc:
        sys.exit(f"collect: {exc}")
