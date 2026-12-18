#!/usr/bin/env python3
"""Regression of the actual CI key stanza, final-image audit and wait launcher."""
import os
from pathlib import Path
import plistlib
import shutil
import stat
import subprocess
import sys
import tempfile
import textwrap
import time

HERE = Path(__file__).resolve().parent
K = Path(sys.argv[1]).resolve()
WORKFLOW = (HERE.parent / ".github/workflows/s9-installer.yml").read_text(encoding="utf-8")
HELPER = HERE / "p1596-ssh-packaging.py"
JOB = "LaunchDaemons/com.hakios.sshd.plist"
DAEMON = "/var/jb/usr/sbin/sshd"
LAUNCHER = "/redwood/bin/p1596-ssh-ready"


def run(args, *, ok=True, **kw):
    p = subprocess.run(args, text=True, capture_output=True, **kw)
    assert (p.returncode == 0) == ok, (args[:2], p.returncode, p.stdout, p.stderr)
    return p.stdout + p.stderr


def write(p, data=b"fixture\n", mode=0o644):
    p.parent.mkdir(parents=True, exist_ok=True, mode=0o755)
    p.write_bytes(data)
    p.chmod(mode)
    return p


def test_umask(tmp):
    ssh_block = WORKFLOW.split("# The installer ordinarily overrides mk-jb's OpenSSH package defaults.\n", 1)[1]
    ssh_block = textwrap.dedent(ssh_block.split('          tools/mk-jb.sh >', 1)[0])
    # Fake executable: creates test text, never real credentials.
    stub = write(tmp / "bin/ssh-keygen", b"""#!/bin/bash
if [[ $1 == -lf ]]; then printf 'fake fixture fingerprint\\n'; exit 0; fi
while (($#)); do
  if [[ $1 == -f ]]; then
    printf 'fixture\\n' > "$2"; printf 'fixture\\n' > "$2.pub"; exit 0
  fi
  shift
done
exit 1
""", 0o755)
    for ssh, auth in (("true", "key"), ("true", "alpine"), ("false", "key")):
        path = tmp / (ssh + "-" + auth)
        path.mkdir()
        env = dict(os.environ, W=str(path), SSH_DEBUG=ssh, SSH_AUTH=auth,
                   PATH=str(stub.parent) + os.pathsep + os.environ["PATH"],
                   DEBUG_SSH_PUBKEY="ssh-ed25519 AAAA fixture")
        run(["bash", "-eu", "-o", "pipefail", "-c",
             "umask 022\nPREINSTALL=''\n" + ssh_block + "\nmkdir public; touch public/fixture"],
            cwd=path, env=env)
        assert stat.S_IMODE((path / "public").stat().st_mode) == 0o755
        assert stat.S_IMODE((path / "public/fixture").stat().st_mode) == 0o644
        if ssh == "true":
            assert stat.S_IMODE((path / "ssh").stat().st_mode) == 0o700
            for name in ("authorized_keys", "ssh_host_ed25519_key"):
                assert stat.S_IMODE((path / "ssh" / name).stat().st_mode) == 0o600
        else:
            assert not (path / "ssh").exists()


def test_images(tmp):
    k = tmp / "kernel"
    u = k / "userland"
    (u / "src").mkdir(parents=True)
    for name in ("build.sh", "com.hakios.sshd.plist"):
        shutil.copyfile(K / "userland" / name, u / name)
    shutil.copytree(K / "tools/apfs", k / "tools/apfs")
    original = plistlib.loads((u / "com.hakios.sshd.plist").read_bytes())
    cli = [sys.executable, "-B", str(HELPER)]
    run([*cli, "stage", str(k)])
    patched = plistlib.loads((u / "com.hakios.sshd.plist").read_bytes())
    assert patched["ProgramArguments"] == [LAUNCHER, *original["ProgramArguments"]]
    assert patched["RunAtLoad"] and "KeepAlive" not in patched
    run(["bash", "-n", str(u / "build.sh")])
    # Separate final volumes, produced by the same pinned writer used in CI.
    root = tmp / "redwood"
    system = tmp / "system"
    for relative in ("bin/p1596-ssh-ready", "lib/libhakios.dylib", "lib/libhakios.sb.dylib",
                     "etc/inject.conf", "LaunchDaemons/fixture.plist"):
        write(root / relative, mode=0o755 if relative.startswith("bin/") else 0o644)
    for path in ("redwood", "System/Cryptexes/OS/System/Library/Caches/com.apple.dyld"):
        (system / path).mkdir(parents=True, mode=0o755)
    for path in (".scion-stamp", "usr/sbin/sshd", "usr/sbin/pwd_mkdb", "etc/fixture"):
        write(system / "jb" / path, mode=0o755 if path.startswith("usr/") else 0o644)
    def image(name, vol, tree):
        run([sys.executable, "-B", str(K / "tools/apfs/mkapfs.py"), "-z", "-o",
             str(u / name), f"{vol}={tree}"])
    image("system.apfs", "System", system)
    image("root.apfs", "redwood", root)
    run([*cli, "audit", str(k), "false"])
    write(root / JOB, plistlib.dumps(patched))
    private = root / "var/root/.ssh"
    for name in ("ssh_host_ed25519_key", "authorized_keys"):
        write(private / name, mode=0o600)
    private.chmod(0o700)
    image("root.apfs", "redwood", root)
    run([*cli, "audit", str(k), "true"])
    assert "without opt-in" in run([*cli, "audit", str(k), "false"], ok=False)
    (root / "lib").chmod(0o700)
    image("root.apfs", "redwood", root)
    assert "metadata for /lib" in run([*cli, "audit", str(k), "true"], ok=False)
    (root / "lib").chmod(0o755)
    (private / "ssh_host_ed25519_key").chmod(0o644)
    image("root.apfs", "redwood", root)
    assert "metadata for /var/root/.ssh/ssh_host_ed25519_key" in run(
        [*cli, "audit", str(k), "true"], ok=False)


def test_launcher(tmp):
    root = tmp / "device"
    prefix = root / "private/var/jb"
    binary = tmp / "ready"
    run(["cc", "-std=c11", "-Wall", "-Wextra", "-Werror",
         f'-DP1596_ROOT="{root}"', f"-DP1596_OWNER={os.getuid()}",
         "-DP1596_WAIT_SECONDS=2", "-DP1596_POLL_SECONDS=1",
         str(HERE / "p1596-ssh-ready.c"), "-o", str(binary)])
    args = [str(binary), DAEMON, "-D", "-o", "PasswordAuthentication=no"]
    write(root / "jb/.scion-stamp", b"expected\n")
    write(prefix / ".scion-stamp", b"previous\n")
    write(prefix / ".seeded")
    write(prefix / "etc/pwd.db")
    write(root / "private/var/root/.ssh/ssh_host_ed25519_key", mode=0o600)
    write(prefix / "usr/sbin/sshd",
          b"""#!/bin/sh
printf 'fake SSHD argv: %s\\n' "$*"
""", 0o755)
    assert "not ready" in run(args, ok=False)  # old stamp and no valid private DB
    write(prefix / ".scion-stamp", b"expected\n")
    p = subprocess.Popen(args, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        time.sleep(0.20)
        assert p.poll() is None                        # must still wait for pwd_mkdb
        write(prefix / "etc/spwd.db", mode=0o600)
        out, err = p.communicate(timeout=5)
        assert p.returncode == 0 and "matching prefix" in err and (
            "fake SSHD argv: -D -o PasswordAuthentication=no" in out)
    finally:
        if p.poll() is None:
            p.kill()
            p.communicate()


if __name__ == "__main__":
    old_mask = os.umask(0o022)
    try:
        # Use a POSIX filesystem for permission tests even when the checkout is on DrvFS.
        with tempfile.TemporaryDirectory(prefix="p1596-packaging-fixture-") as dirname:
            tmp = Path(dirname)
            test_umask(tmp)
            test_images(tmp)
            test_launcher(tmp)
    finally:
        os.umask(old_mask)
    print("PASS isolated SSH umask, final APFS modes, and bounded ready/exec path")
