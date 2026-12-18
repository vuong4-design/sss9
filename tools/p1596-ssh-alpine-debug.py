#!/usr/bin/env python3
"""P1596 installer-local opt-in root/alpine SSH debug overlay.

The stock s-kernel sshd service is KEY ONLY and remains unchanged in git.
This script modifies only a disposable CI kernel checkout, BEFORE userland/build.sh
copies the plist and the Procursus prefix into the debug image. No device access.
"""
import argparse
import os
from pathlib import Path
import plistlib
import re
import secrets
import subprocess
import tempfile


def require(cond, msg):
    if not cond:
        raise RuntimeError(msg)


def master_root_line(path):
    data = Path(path).read_text(encoding="utf-8")
    rows = data.splitlines(keepends=True)
    matches = [i for i, row in enumerate(rows) if row.startswith("root:")]
    require(len(matches) == 1, "master.passwd must contain exactly one root account")
    i = matches[0]
    parts = rows[i].rstrip("\r\n").split(":")
    require(len(parts) >= 10 and parts[2:4] == ["0", "0"], "root account layout/UID/GID mismatch")
    return rows, i, parts


def check_plist(path, alpine):
    with open(path, "rb") as stream:
        job = plistlib.load(stream)
    require(job.get("Label") == "com.hakios.sshd", "unexpected launchd job")
    args = job.get("ProgramArguments")
    require(isinstance(args, list) and bool(args), "missing SSH arguments")
    if args[0] == "/redwood/bin/p1596-ssh-ready":
        args = args[1:]
    require(args[:2] == ["/var/jb/usr/sbin/sshd", "-D"], "unexpected SSH program")
    opts = {args[i + 1] for i, item in enumerate(args[:-1]) if item == "-o"}
    base = {"UsePAM=no", "AuthorizedKeysFile=/var/root/.ssh/authorized_keys"}
    require(base.issubset(opts), "SSH missing key-only baseline")
    if alpine:
        for option in ("PasswordAuthentication=yes", "PermitRootLogin=yes",
                       "PubkeyAuthentication=no", "PermitEmptyPasswords=no",
                       "KbdInteractiveAuthentication=no", "AllowUsers=root", "MaxAuthTries=3"):
            require(option in opts, "SSH alpine option missing: " + option)
        require("PasswordAuthentication=no" not in opts and "PermitRootLogin=prohibit-password" not in opts,
                "contradictory SSH options")
    else:
        require("PasswordAuthentication=no" in opts and "PermitRootLogin=prohibit-password" in opts,
                "base job should be key-only")
    return job, args, opts


def stage(master, plist):
    require(os.environ.get("P1596_ALPINE_SSH_DEBUG") == "1",
            "refusing root/alpine without the explicit P1596_ALPINE_SSH_DEBUG=1 build gate")
    root = Path(master)
    jobfile = Path(plist)
    require(root.is_file() and not root.is_symlink(), "expected local Procursus master.passwd file")
    require(jobfile.is_file() and not jobfile.is_symlink(), "expected local source sshd plist")
    rows, index, parts = master_root_line(root)
    job, args, _ = check_plist(jobfile, False)
    # macOS/iOS traditional crypt supports MD5-crypt ($1$). The root account
    # hash is generated with a fresh salt and never prints a plaintext password.
    # On-device password verification still requires a short guarded test.
    salt = secrets.token_hex(4)
    cmd = subprocess.run(["openssl", "passwd", "-1", "-salt", salt, "alpine"],
                         capture_output=True, text=True)
    require(cmd.returncode == 0 and
            re.fullmatch(r"\$1\$[A-Za-z0-9]+\$[./A-Za-z0-9]{22}", cmd.stdout.strip()) is not None,
            "failed to generate MD5-crypt root password hash")
    parts[1] = cmd.stdout.strip()
    suffix = "\r\n" if rows[index].endswith("\r\n") else "\n"
    rows[index] = ":".join(parts) + suffix
    # The checked-in key-only launchd service is patched in a temporary
    # checked-out kernel tree. No global sshd_config file is modified.
    new_args = [
        "PasswordAuthentication=yes" if arg == "PasswordAuthentication=no" else
        "PermitRootLogin=yes" if arg == "PermitRootLogin=prohibit-password" else arg
        for arg in args
    ]
    new_args += ["-o", "PubkeyAuthentication=no",
                 "-o", "PermitEmptyPasswords=no",
                 "-o", "KbdInteractiveAuthentication=no",
                 "-o", "AllowUsers=root",
                 "-o", "MaxAuthTries=3"]
    job["ProgramArguments"] = new_args
    with tempfile.NamedTemporaryFile(mode="wb", delete=False, dir=jobfile.parent,
                                     prefix=".p1596-sshd-", suffix=".plist") as tmp:
        plistlib.dump(job, tmp)
        staged = Path(tmp.name)
    try:
        check_plist(staged, True)
        root.write_text("".join(rows), encoding="utf-8", newline="")
        os.replace(staged, jobfile)
    finally:
        staged.unlink(missing_ok=True)
    print("PASS P1596 Alpine SSH staging: root password hashed; explicit root/password SSH mode, no public-key login")
    print("WARNING P1596: root/alpine is publicly known; use only on an isolated trusted debug LAN")


def audit(master, plist):
    _, _, fields = master_root_line(master)
    require(re.fullmatch(r"\$1\$[A-Za-z0-9]+\$[./A-Za-z0-9]{22}", fields[1]) is not None,
            "staged Procursus root password hash absent")
    check_plist(plist, True)
    print("PASS P1596 Alpine SSH audit: root hash and password-only service in built image")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("stage", "audit"))
    parser.add_argument("master_passwd")
    parser.add_argument("sshd_plist")
    args = parser.parse_args()
    if args.action == "stage":
        stage(args.master_passwd, args.sshd_plist)
    else:
        audit(args.master_passwd, args.sshd_plist)


if __name__ == "__main__":
    main()
