#!/usr/bin/env python3
"""Stage the opt-in SSH readiness job and audit metadata from final APFS images."""
import argparse
from pathlib import Path
import plistlib
import shutil
import stat
import sys

HERE = Path(__file__).resolve().parent
DAEMON = "/var/jb/usr/sbin/sshd"
LAUNCHER = "/redwood/bin/p1596-ssh-ready"


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def replace_once(text, old, new):
    require(text.count(old) == 1, "pinned userland/build.sh staging anchor changed")
    return text.replace(old, new, 1)


def stage(kernel):
    """Only in the workflow's disposable kernel checkout, when ssh_debug is true."""
    userland = kernel / "userland"
    script = userland / "build.sh"
    text = script.read_text(encoding="utf-8")
    for anchor, addition in (
        ("\t\t$DYN -o obj/jb_seed src/jb_seed.c",
         "\n\t\t$DYN -Wall -Wextra -Werror -o obj/p1596-ssh-ready src/p1596-ssh-ready.c"),
        ("\t[ -f obj/jb_seed ] && cp obj/jb_seed root/bin/",
         "\n\t[ -f obj/p1596-ssh-ready ] && install -m 0755 obj/p1596-ssh-ready root/bin/"),
        ("\t\tmkdir -p root/var/root/.ssh",
         "\n\t\tchmod 0700 root/var/root/.ssh"),
        ("\t\t\tcp ../ssh/$k root/var/root/.ssh/$k",
         "\n\t\t\tchmod 0600 root/var/root/.ssh/$k"),
    ):
        text = replace_once(text, anchor + "\n", anchor + addition + "\n")
    path = userland / "com.hakios.sshd.plist"
    job = plistlib.loads(path.read_bytes())
    args = job.get("ProgramArguments")
    require(job.get("Label") == "com.hakios.sshd" and isinstance(args, list) and
            len(args) >= 2 and args[:2] == [DAEMON, "-D"], "unexpected stock SSH job")
    # Keep all sshd flags/config. The native launcher waits without holding up
    # SpringBoard. One launch per boot avoids restarting on a bad prefix.
    require("Program" not in job and job.get("RunAtLoad") is True, "unexpected launchd startup")
    job["ProgramArguments"] = [LAUNCHER, *args]
    job.pop("KeepAlive", None)
    job.pop("ThrottleInterval", None)
    shutil.copyfile(HERE / "p1596-ssh-ready.c", userland / "src/p1596-ssh-ready.c")
    script.write_text(text, encoding="utf-8", newline="\n")
    path.write_bytes(plistlib.dumps(job))
    path.chmod(0o644)  # The launchd configuration has no key material.
    print("PASS P1596 SSH overlay: preserves sshd arguments; waits once for seeded prefix")


def image_entry(volume, path):
    found = volume.lookup(path)
    return None if found is None else volume.inode(found[0])


def inode_mode(volume, path, file_type, required, forbidden, exact=None):
    ino = image_entry(volume, path)
    require(ino is not None, "missing packaged path: " + path)
    mode = stat.S_IMODE(ino.mode)
    require(stat.S_IFMT(ino.mode) == file_type and ino.owner == 0 and ino.group == 0 and
            mode & required == required and not mode & forbidden and
            (exact is None or mode == exact),
            f"unsafe packaged metadata for {path}: mode={mode:04o} uid={ino.owner} gid={ino.group}")
    return ino


def audit(kernel, ssh):
    # This is the checkout's read-only APFS reader, not a check of staged file
    # permissions. Do not read or print either private key or authorized_keys.
    sys.path.insert(0, str(kernel / "tools/apfs"))
    from apfs import Container, pick_volume

    u = kernel / "userland"
    root = Container(str(u / "root.apfs"))
    try:
        redwood = pick_volume(root, "redwood")
        for path in ("/", "/bin", "/etc", "/lib", "/LaunchDaemons"):
            inode_mode(redwood, path, stat.S_IFDIR, 0o055, 0o022)
        for path in ("/lib/libhakios.dylib", "/lib/libhakios.sb.dylib", "/etc/inject.conf"):
            inode_mode(redwood, path, stat.S_IFREG, 0o044, 0o022)
        job_path = "/LaunchDaemons/com.hakios.sshd.plist"
        if ssh:
            raw = inode_mode(redwood, job_path, stat.S_IFREG, 0o044, 0o022).contents()
            job = plistlib.loads(raw)
            require(job.get("Label") == "com.hakios.sshd" and
                    job.get("ProgramArguments", [])[:3] == [LAUNCHER, DAEMON, "-D"] and
                    job.get("RunAtLoad") is True and not job.get("KeepAlive"),
                    "shipped SSH job bypasses prefix readiness")
            inode_mode(redwood, "/bin/p1596-ssh-ready", stat.S_IFREG, 0o111, 0o022)
            inode_mode(redwood, "/var/root/.ssh", stat.S_IFDIR, 0, 0, exact=0o700)
            for path in ("authorized_keys", "ssh_host_ed25519_key"):
                inode_mode(redwood, "/var/root/.ssh/" + path, stat.S_IFREG, 0, 0, exact=0o600)
        else:
            require(image_entry(redwood, job_path) is None, "SSH job present without opt-in")
    finally:
        root.close()

    system = Container(str(u / "system.apfs"))
    try:
        vol = pick_volume(system, "System")
        # build.sh creates these directories before it copies the cryptex or
        # overlays a manifest. The dyld cache path must remain traversable.
        for path in ("/redwood", "/System/Cryptexes", "/System/Cryptexes/OS",
                     "/System/Cryptexes/OS/System/Library/Caches/com.apple.dyld"):
            inode_mode(vol, path, stat.S_IFDIR, 0o011, 0o022)
        if ssh:
            for path in ("/jb", "/jb/usr", "/jb/usr/sbin", "/jb/etc"):
                inode_mode(vol, path, stat.S_IFDIR, 0o100, 0o022)
            inode_mode(vol, "/jb/.scion-stamp", stat.S_IFREG, 0o400, 0o022)
            for path in ("/jb/usr/sbin/sshd", "/jb/usr/sbin/pwd_mkdb"):
                inode_mode(vol, path, stat.S_IFREG, 0o100, 0o022)
    finally:
        system.close()
    print("PASS P1596 final root/System APFS metadata (host image audit, not boot qualification)")


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("stage").add_argument("kernel", type=Path)
    cmd = sub.add_parser("audit")
    cmd.add_argument("kernel", type=Path)
    cmd.add_argument("ssh_debug", choices=("true", "false"))
    args = parser.parse_args()
    try:
        if args.action == "stage":
            stage(args.kernel)
        else:
            audit(args.kernel, args.ssh_debug == "true")
    except (RuntimeError, OSError, ValueError) as exc:
        print(f"P1596 packaging: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
