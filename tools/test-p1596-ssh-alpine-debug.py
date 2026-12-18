#!/usr/bin/env python3
"""Offline regression of opt-in P1596 root/alpine overlay (fake Procursus account).
Only temporary files in this repository; NEVER touches real user/password DB.
"""
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
SCRIPT = HERE / "p1596-ssh-alpine-debug.py"
KERNEL = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else (HERE / "../../_diag_kernel").resolve()
SOURCE_PLIST = KERNEL / "userland/com.hakios.sshd.plist"

def verify(cond, msg):
    if not cond:
        raise AssertionError(msg)

def invoke(args, env=None):
    return subprocess.run([sys.executable, str(SCRIPT), *[str(p) for p in args]],
                          text=True, capture_output=True, env=env)

verify(SOURCE_PLIST.is_file(), "source key-only sshd plist unavailable")
with tempfile.TemporaryDirectory(prefix=".p1596-alpine-fixture-", dir=HERE) as tmp:
    tmp = Path(tmp)
    master=tmp/"master.passwd"
    plist=tmp/"com.hakios.sshd.plist"
    master.write_text("root:*:0:0::0:0:System Administrator:/var/root:/bin/sh\n"
                      "mobile:*:501:501::0:0:Mobile User:/var/mobile:/bin/sh\n",encoding="utf8")
    shutil.copyfile(SOURCE_PLIST,plist)
    allowed=dict(os.environ, P1596_ALPINE_SSH_DEBUG="1")
    denied=dict(os.environ)
    denied.pop("P1596_ALPINE_SSH_DEBUG",None)
    fail=invoke(("stage",master,plist),denied)
    verify(fail.returncode!=0 and "explicit" in fail.stderr, "staging must require opt-in")
    verify(master.read_text().startswith("root:*:"), "denied staging changed passwd")
    with plist.open("rb") as f: old=plistlib.load(f)
    verify("PasswordAuthentication=no" in old["ProgramArguments"], "key-only original not preserved")
    bad=tmp/"bad.passwd"
    bad.write_text("root:*:100:0::0:0:Other:/tmp:/bin/sh\n",encoding="utf8")
    fail=invoke(("stage",bad,plist),allowed)
    verify(fail.returncode!=0 and "layout" in fail.stderr, "wrong root UID should fail")
    if shutil.which("openssl") is None:
        print("SKIP full password crypt test: host openssl absent; checked opt-in/fail-closed paths")
    else:
        passed=invoke(("stage",master,plist),allowed)
        verify(passed.returncode==0, "explicit alpine stage failed: "+passed.stderr[-1200:])
        passed=invoke(("audit",master,plist))
        verify(passed.returncode==0, "audit failed: "+passed.stderr[-1200:])
        root=master.read_text(encoding="utf8").splitlines()[0].split(":")
        verify(root[0]=="root" and root[2:4]==["0","0"], "root uid/gid changed")
        hash=root[1]
        match=re.fullmatch(r"\$1\$([A-Za-z0-9]+)\$[./A-Za-z0-9]{22}",hash)
        verify(match is not None, "no MD5-crypt hash in master passwd")
        crypt=subprocess.run(["openssl","passwd","-1","-salt",match.group(1),"alpine"],
                             capture_output=True,text=True)
        verify(crypt.returncode==0 and hash==crypt.stdout.strip(),"password not actually alpine")
        verify("alpine" not in master.read_text(encoding="utf8"),"plaintext alpine stored in master passwd")
        with plist.open("rb") as f: job=plistlib.load(f)
        args=job["ProgramArguments"]
        for requirement in ("PasswordAuthentication=yes","PermitRootLogin=yes",
                            "PubkeyAuthentication=no","UsePAM=no","AllowUsers=root"):
            verify(requirement in args,"SSH option not patched: "+requirement)
        verify("PasswordAuthentication=no" not in args,"contradictory SSH service")
        print("PASS alpine fixture: password hash matches alpine; plaintext absent; SSH password-only and root-only")
    shutil.copyfile(SOURCE_PLIST,plist)
    with plist.open("rb") as f: original=plistlib.load(f)
    verify("PasswordAuthentication=no" in original["ProgramArguments"],"baseline key-only unexpectedly modified")
print("PASS no kernel source changes, no device, no real credentials")
