#!/usr/bin/env python3
"""Stage small, sanitized, allowlisted build text after a PanVK failure."""
import argparse
import json
from pathlib import Path
import re

# Paths are relative to the runner work area, not user-supplied.
FILES = {
    "panvk.log": "panvk.log",
    "meson-setup.log": "k/xnu-deps/build/panvk/meson-setup.log",
    "ninja-ios.log": "k/xnu-deps/build/panvk/ninja-ios.log",
    "meson-log.txt": "k/xnu-deps/build/panvk/build/meson-logs/meson-log.txt",
    "meson-setup-p12751.log": "k/xnu-deps/build/panvk/meson-setup-p12751.log",
    "ninja-p12751.log": "k/xnu-deps/build/panvk/ninja-p12751.log",
    "meson-log-p12751.txt": "k/xnu-deps/build/panvk/build-p12751/meson-logs/meson-log.txt",
}
TAIL_LIMIT = 128 * 1024
SECRET_LINE = re.compile(
    r"(?i)\b(?:authorization|proxy-authorization|cookie|password|passwd|credential|"
    r"(?:[a-z0-9]+[_-])*(?:secret|token|private[_-]?key|api[_-]?key|access[_-]?key))\b"
    r"\s*[:=]|\bBearer +[a-zA-Z0-9_.+/=-]+|\bgh[pousr]_[a-zA-Z0-9_]+|"
    r"\bgithub_pat_[a-zA-Z0-9_]+|^ *[A-Z][A-Z0-9_]{2,} *=|^ *env:"
)
PHASE = re.compile(r"^\[panvk\] failed phase=([a-z][a-z-]{1,32}) status=(\d{1,3})$", re.MULTILINE)
URL = re.compile(r"""(?i)\b(?:https?|ssh|ftp|git)://[^\s'"<>]+""")
ESCAPE = re.compile(r"[\x00-\x08\x0b-\x1f\x7f]")


def sanitized(data):
    # Keep compiler text only; reject a binary fallback or archive with a .log name.
    if any(data.startswith(sig) for sig in (b"\x7fELF", b"PK\x03\x04", b"\xfd7zXZ", b"\x1f\x8b")) or b"\0" in data:
        return None
    lines, hide_pem = [], False
    for raw in data.decode("utf8", errors="replace").splitlines():
        line = ESCAPE.sub("", raw)
        if "-----BEGIN " in line:
            hide_pem = True
        if hide_pem:
            if "-----END " in line:
                hide_pem = False
            continue
        if SECRET_LINE.search(line):
            lines.append("[redacted credential or environment line]")
            continue
        # Drop all full URLs, including userinfo, query, fragments and possible signed path.
        lines.append(URL.sub("<url omitted>", line))
    return "\n".join(lines) + ("\n" if lines else "")


def collect(work, rc):
    work = work.resolve(strict=True)
    out = work / "panvk-build-evidence"
    if out.is_symlink():
        raise ValueError("unsafe evidence directory")
    out.mkdir(exist_ok=True)
    if not out.resolve(strict=True).is_relative_to(work):
        raise ValueError("unsafe evidence root")
    inventory, phase = {}, "unknown"
    for name, rel in FILES.items():
        path = work / rel
        try:
            resolved = path.resolve(strict=True)
            if resolved != path or not resolved.is_relative_to(work) or not resolved.is_file():
                inventory[name] = "unsafe"
                continue
            with resolved.open("rb") as f:
                end = f.seek(0, 2)
                f.seek(max(0, end - TAIL_LIMIT))
                data = f.read(TAIL_LIMIT)
            if name == "panvk.log":
                matches = PHASE.findall(data.decode("utf8", errors="replace"))
                if matches and int(matches[-1][1]) == rc:
                    phase = matches[-1][0]
            text = sanitized(data)
            if text is None:
                inventory[name] = "not text"
                continue
            if not text:
                inventory[name] = "empty"
                continue
            target = out / name
            if target.is_symlink():
                inventory[name] = "unsafe output"
                continue
            prefix = "[tail only; original file exceeded byte limit]\n" if end > TAIL_LIMIT else ""
            target.write_text(prefix + text, encoding="utf8")
            inventory[name] = "tail saved" if prefix else "saved"
        except FileNotFoundError:
            inventory[name] = "missing"
        except OSError:
            inventory[name] = "unreadable"
    receipt = {"format": "p1596-panvk-build-failure-v1", "phase": phase, "exit_status": rc, "logs": inventory}
    status = out / "status.json"
    if status.is_symlink():
        raise ValueError("unsafe status output")
    status.write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf8")
    print(f"PanVK evidence: phase={phase} exit={rc}; see panvk-build-evidence artifact")
    return receipt


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--work", type=Path, required=True)
    parser.add_argument("--status", type=int, choices=range(1, 256), required=True)
    args = parser.parse_args()
    collect(args.work, args.status)
