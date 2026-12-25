"""Compare two complete S9 Check app exports, oldest first. Python 3.10+."""
import argparse
from datetime import datetime
import json
from pathlib import Path
import re
import sys

from cloud_events import STATES, SYNC_STATES

SUPPORT = {"supported", "unsupported", "missing", "exception", "timeout"}
PROBES = {"app_attest": SUPPORT, "device_check": SUPPORT, **STATES}
LOGS = ("device_check", "cloudkit")
STAGES = ("account", "save", "fetch", "delete", "verify")
FIELDS = ([f"probe.{api}" for api in PROBES] + [f"log.{api}" for api in LOGS] +
          ["sync.result"] + [f"sync.{step}" for step in STAGES])
LIMIT = 65536
MAX_ENTRIES = 32


def require(condition):
    if not condition:
        raise ValueError("invalid or incomplete S9 Check report")


def unique(pairs):
    obj = dict(pairs)
    require(len(obj) == len(pairs))
    return obj


def stamp(value):
    require(isinstance(value, str) and re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z", value))
    datetime.strptime(value, "%Y-%m-%dT%H:%M:%SZ")
    return value


def validate_sync(account, stages, result):
    # The same successful path and cleanup precedence as SyncPolicy.h.
    if not stages:
        gate = {"available": "not_run", "not_configured": "not_configured", "missing": "missing"}
        require(result == gate.get(account, "account_unavailable"))
        return
    require(account == "available" and "account" in stages)
    if stages["account"] != "ok":
        require(len(stages) == 1)
        expected = "account_timeout" if stages["account"] == "timeout" else "blocked"
    elif stages.get("save") in ("timeout", "error"):
        require(len(stages) == 2)
        expected = "save_unconfirmed" if stages["save"] == "timeout" else "save_failed"
    else:
        require(len(stages) == len(STAGES) and stages["save"] == "ok")
        if stages["verify"] != "absent":
            expected = "cleanup_unconfirmed"
        elif stages["delete"] != "ok":
            expected = "delete_unconfirmed"
        else:
            expected = {"ok": "passed", "mismatch": "mismatch", "error": "fetch_failed",
                        "timeout": "fetch_timeout"}[stages["fetch"]]
    require(result == expected)


def read_run(stream):
    """Recompute observations from bounded rows, never copy a summary or filename."""
    data = stream.read(LIMIT + 1)
    require(0 < len(data) <= LIMIT)
    lines = data.decode("utf-8-sig").splitlines()
    require(10 <= len(lines) <= len(FIELDS) + MAX_ENTRIES + 1)
    rows = [json.loads(line, object_pairs_hook=unique) for line in lines]
    require(all(isinstance(row, dict) for row in rows))
    end = rows.pop()
    require(end.get("event") == "summary" and end.get("schema") == "s9check/1")
    version = end.get("version")
    require(isinstance(version, str) and re.fullmatch(r"[0-9]{1,3}\.[0-9]{1,3}", version))
    info = dict(started=stamp(end.get("started")), version=version)
    stamp(end.get("exported"))
    counts = dict(probe=0, log=0, log_entry=0, sync=0)
    probes, logs, stages, values = {}, {}, {}, {}
    errors = {api: dict(faults=0, codes=[]) for api in LOGS}
    for row in rows:
        kind, api, state = (row.get(k) for k in ("event", "api", "state"))
        require(all(isinstance(s, str) for s in (kind, api, state)) and kind in counts)
        stamp(row.get("timestamp"))
        counts[kind] += 1
        code = row.get("code")
        if "code" in row:
            require(type(code) is int and -(2**31) <= code < 2**31)
        if kind == "log_entry":
            require(api in errors and counts[kind] <= MAX_ENTRIES)
            if state == "fault" and code is None:
                errors[api]["faults"] += 1
            else:
                require(state == "error" and code is not None)
                errors[api]["codes"].append(code)
            continue
        field = f"{kind}.{api}"
        require(field not in values)
        if kind == "probe":
            require(state in PROBES.get(api, ()))
            probes[api] = state
        elif kind == "log":
            require(api in LOGS and state in {"ok", "partial", "unavailable", "timeout"})
            logs[api] = state
        else:
            require(state in SYNC_STATES.get(api, ()))
            if api != "result":
                stages[api] = state
        values[field] = dict(state=state)
        if code is not None:
            require((field == "probe.cloud_account" and state == "error") or
                    (field == "probe.local_keychain" and state in {
                        "add_failed", "read_failed", "cleanup_failed", "cleanup_unconfirmed"}) or
                    (kind == "sync" and api in STAGES and state in {"blocked", "error"}))
            values[field]["code"] = code
    require(len(probes) == len(PROBES) and len(logs) == len(LOGS) and "sync.result" in values)
    result = values["sync.result"]["state"]
    validate_sync(probes["cloud_account"], stages, result)
    for api, log in errors.items():
        log["codes"].sort()
        values[f"log.{api}"].update(log)
    require(isinstance(end.get("counts"), dict) and all(type(n) is int for n in end["counts"].values()))
    require(end["counts"] == counts and end.get("probes") == probes and
            end.get("logs") == logs and end.get("sync") == result)
    return info, values


def compare(before, after):
    """Omit absent-on-both P7 stages. A stage missing on one side compares as null."""
    old, left = before
    new, right = after
    keys = [key for key in FIELDS if key in left or key in right]
    changes = [dict(event="change", field=key, before=left.get(key), after=right.get(key))
               for key in keys if left.get(key) != right.get(key)]
    changes.append(dict(event="summary", schema="s9check-diff/1", before=old, after=new,
                        compared=len(keys), changed=len(changes), unchanged=len(keys)-len(changes)))
    return changes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("-o", "--output", type=Path, help="new JSONL file, defaults to stdout")
    args = parser.parse_args()
    runs = []
    for side in ("before", "after"):
        try:
            with getattr(args, side).open("rb") as stream:
                runs.append(read_run(stream))
        except (ValueError, RecursionError, OSError):
            parser.error(f"{side}: expected one complete s9check/1 app report (max 64 KiB)")
    text = "".join(json.dumps(row, separators=(",", ":"), sort_keys=True) + "\n"
                   for row in compare(*runs))
    if args.output is None:
        sys.stdout.write(text)
    else:
        try:
            with args.output.open("x", encoding="utf-8", newline="\n") as output:
                output.write(text)
        except OSError:
            parser.error("cannot create a new output file, check path and permissions")


if __name__ == "__main__":
    main()
