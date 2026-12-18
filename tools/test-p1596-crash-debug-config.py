#!/usr/bin/env python3
"""Offline contract test: P1596 opt-in crash jobs and key-only SSH; no device/network."""
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve()
INSTALLER = HERE.parents[1]
KERNEL = Path(sys.argv[1]).resolve() if len(sys.argv)>1 else INSTALLER.parent / "_diag_kernel"

def require(ok,msg):
    if not ok: raise AssertionError(msg)

workflow=(INSTALLER / ".github/workflows/s9-installer.yml").read_text(encoding="utf-8")
for name in ("crash_diagnostics","ssh_debug"):
    require(bool(re.search(r"(?m)^      "+name+r":\s*\n(?:        .*\n)*?        default: false\s*$",workflow)),name+" must default false")
for fragment in (
    "export ALLOW='ReportCrash osanalytics'",
    "unset ALLOW",
    'export PREINSTALL="$PREINSTALL openssh-server openssh-client openssh-sftp-server libssl3 libmd0"',
    "S9_DEBUG_SSH_PUBKEY",
    "ssh_auth:",
    "default: alpine",
    'SSH_AUTH: ${{ inputs.ssh_auth }}',
    "ssh_auth=key requires secret S9_DEBUG_SSH_PUBKEY",
    "P1596_ALPINE_SSH_DEBUG=1 python3 devices/starlte/tools/p1596-ssh-alpine-debug.py stage",
    "python3 devices/starlte/tools/p1596-ssh-alpine-debug.py audit",
    "test-p1596-ssh-alpine-debug.py",
    "ssh_auth=%s scope=build_only_not_runtime",
    "ssh-keygen -lf ssh/authorized_keys",
    "ssh-keygen -q -t ed25519 -N ''",
    "chmod 600 ssh/authorized_keys ssh/ssh_host_ed25519_key",
    "test -s userland/root/LaunchDaemons/com.hakios.sshd.plist",
    'find userland/root/LaunchDaemons -maxdepth 1 -type f -name "*$svc*.plist"',
    "P1596-DEBUG-BUILD.txt",
    "P1596-SSH-HOST-FINGERPRINT.txt",
):
    require(fragment in workflow,"missing build contract: "+fragment)
for bad in ("PermitRootLogin=yes","PasswordAuthentication=yes","StrictHostKeyChecking=no"):
    require(bad not in workflow,"unsafe SSH override: "+bad)
try:
    import yaml
    doc=yaml.safe_load(workflow)
    inputs=doc.get("on",doc.get(True))["workflow_dispatch"]["inputs"]
    require(inputs["crash_diagnostics"]["default"] is False and inputs["ssh_debug"]["default"] is False,"YAML switch defaults")
    require(inputs["ssh_auth"]["default"] == "alpine" and inputs["ssh_auth"]["options"] == ["alpine","key"],"SSH auth choice/default")
    steps=doc["jobs"]["installer"]["steps"]
    build=next(x for x in steps if x.get("name","").startswith("The small root"))
    for key in ("CRASH_DIAGNOSTICS","SSH_DEBUG","SSH_AUTH","DEBUG_SSH_PUBKEY"):
        require(key in build["env"],"build missing "+key)
    if shutil.which("bash"):
        selected=[x for x in steps if x.get("name","").startswith(("Refuse truncated S9", "The small root"))]
        require(len(selected)==2,"preflight/build steps missing")
        for step in selected:
            syntax=subprocess.run(["bash","-n"],input=step["run"].encode("utf-8"),capture_output=True)
            require(syntax.returncode==0,"Bash syntax: "+step["name"]+": "+syntax.stderr.decode(errors="replace")[-500:])
        print("PASS Bash -n: preflight and userland build step scripts")
except ImportError:
    print("SKIP YAML structural parse: optional PyYAML unavailable")
print("PASS installer opt-in build inputs, package/key/job checks, no unsafe SSH switch")

script=KERNEL/"userland/mkjobs.py"
build=KERNEL/"userland/build.sh"
sshd=KERNEL/"userland/com.hakios.sshd.plist"
require(all(x.is_file() for x in (script,build,sshd)),"kernel source not available")
src=build.read_text(encoding="utf8")
for frag in ("../ssh/authorized_keys","ssh_host_ed25519_key","com.hakios.sshd.plist","root/etc/var.skel"):
    require(frag in src,"missing SSH packaging source: "+frag)
require("os.environ.get('ALLOW', '').split()" in script.read_text(encoding="utf8"),"missing ALLOW")
with sshd.open("rb") as f: argv=plistlib.load(f)["ProgramArguments"]
for frag in ("UsePAM=no","PasswordAuthentication=no","PermitRootLogin=prohibit-password",
             "AuthorizedKeysFile=/var/root/.ssh/authorized_keys"):
    require(frag in argv,"root key-only SSH config absent: "+frag)
print("PASS inherited kernel key-only sshd launch and persisted authorized_keys staging")

with tempfile.TemporaryDirectory(prefix=".p1596-job-fixture-",dir=HERE.parent) as td:
    root=Path(td)/"rootfs";plists=root/"System/Library/LaunchDaemons";plists.mkdir(parents=True)
    labels=["com.apple.ReportCrash","com.apple.osanalytics.osanalyticshelper","com.apple.other"]
    for label in labels:
        prog="/usr/libexec/"+label.split(".")[-1]
        file=root/prog.lstrip("/");file.parent.mkdir(parents=True,exist_ok=True);file.write_bytes(b"fixture")
        with (plists/(label+".plist")).open("wb") as f:
            plistlib.dump(dict(Label=label,Program=prog,MachServices={label:True},
                               RunAtLoad=True,KeepAlive=True),f)
    for allow,want in (("",{"com.apple.other"}),("ReportCrash osanalytics",set(labels))):
        dest=Path(td)/("allowed" if allow else "denied")
        env=dict(os.environ);env["ALLOW"]=allow
        out=subprocess.run([sys.executable,str(script),"--rest",str(root),str(dest)],
                           cwd=script.parent,env=env,capture_output=True,text=True)
        require(out.returncode==0,"mkjobs fixture failed: "+out.stderr[-600:])
        got={p.stem for p in dest.glob("*.plist")}
        require(got==want,"ALLOW="+repr(allow)+" has unexpected jobs "+repr(got))
        for label in got:
            with (dest/(label+".plist")).open("rb") as f: job=plistlib.load(f)
            require("RunAtLoad" not in job and "KeepAlive" not in job,"forced launch in "+label)
            require(job.get("MachServices",{}).get(label) is True,"no MachService "+label)
        print("PASS mkjobs ALLOW=%r: %d on-demand jobs, no KeepAlive"%(allow,len(got)))
print("PASS offline fixture; no kernel, USB, SSH session or flashed device changed")
