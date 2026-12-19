#!/usr/bin/env python3
"""Verify the actual standalone BOOT payload; no installer or device access."""
import argparse
import hashlib
import json
import mmap
from pathlib import Path
import plistlib
import re
import stat
import struct
import sys

KERNEL_SHA = "112a2d2bd0f7dedd759113c4610f9530580ed973"
PACKAGING_SHA = "54ae71c61be964582d2b97b5f3e5cee9fee481a9"
BASE_INSTALLER = "90106cd7aaa2b63ee2fb1f65f0e5b53bf803dcaa"
RUNTIME = "metal2vulkan-720ef1ce9ae2-c22927fe6fb4edb4"
# #26 telemetry: payload command line after the two loader fields, NOT the
# loader-added debug, rd, ufs_shared_pa or hakios_kver prefix.
LOCKED_ARGS = (
    "cpus=8 bootcpu=2 ufs=3 ufs_write=1 wifi=1 cam=5 brightness_bridge=1 camtl=0 "
    "metal=2 mfc=5 poster_retry=2 system_apfs=ufs_SYSTEM var_hfs=ufs_USERDATA_data "
    "shub=6 bt=7 fps_log=1 hi=2 panel=1 p122=1 p12_gpu_boot_auto=1 mali_gov=1 "
    "mali_gov_frame=450 mali_probe=1 p3power=1 max77705_fg_s=10 p1273=1 p1274=1 "
    "p1275=1 p12751=1 p12752=1 p12753=1 p12754=1 p127545_qch=1 p127545_disp=1 "
    "p127545_ect=1 p1277=1 p1278=2 p1279=1 c68=1"
)
OFF = re.compile(r"reportcrash|osanalytics|sshd|p1596-ssh-ready", re.I)


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    with path.open("rb") as data:
        return hashlib.file_digest(data, "sha256").hexdigest()


def entries(data, at):
    size, = struct.unpack_from("<I", data, at + 4)
    end, pos = at + 8 + size, at + 8
    if not 120 <= size <= 0x04000000 or end > len(data):
        return {}
    out = {}
    while pos + 24 <= end:
        name, count, reserved = struct.unpack_from("<16sII", data, pos)
        name = name.split(b"\0", 1)[0]
        pos += 24
        if not name:
            return out if count == reserved == 0 and pos == end else {}
        aligned = (count + 15) & ~15
        if not count or pos + aligned > end or reserved or name in out or len(out) >= 8:
            return {}
        out[name] = (pos, pos + count)
        pos += aligned
    return {}


def audit_boot(boot, kernel, root):
    with boot.open("rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as data:
        require(data[:8] == b"ANDROID!", "not an Android BOOT image")
        require(len(data) <= 0x08000000, "unexpectedly large standalone BOOT image")
        # starlte uses an uncompressed boot shim/UEFI/payload. Reject extras,
        # e.g. checkpoint or USB-receive mode, instead of silently accepting.
        allowed = {b"loader.efi", b"kernel", b"ramdisk", b"cmdline"}
        parsed, pos = [], 0
        while (pos := data.find(b"XNUP", pos)) != -1:
            out = entries(data, pos) if pos + 8 <= len(data) else {}
            if allowed <= out.keys() <= (allowed | {b"kernel.ver"}):
                parsed.append(out)
            pos += 4
        require(len(parsed) == 1, "expected exactly one intact release BOOT payload")
        out = parsed[0]
        for name, file in ((b"kernel", kernel), (b"ramdisk", root)):
            a, b = out[name]
            with memoryview(data)[a:b] as view:
                require(hashlib.sha256(view).hexdigest() == digest(file),
                        "BOOT payload does not contain the audited " + name.decode())
        a, b = out[b"cmdline"]
        m = re.fullmatch(rb"loader_return_after=0 epoch=[0-9]+ (.*)\0", data[a:b])
        require(m and m[1].decode("ascii") == LOCKED_ARGS, "BOOT arguments differ from #26")


def job_labels(volume):
    launch = volume.lookup("/LaunchDaemons")
    require(launch is not None and launch[1] == 4, "Redwood LaunchDaemons missing")
    labels = []
    for filename, ino, entry_type in volume.dir_entries(launch[0]):
        if not filename.endswith(".plist"):
            continue
        require(entry_type == 8, "non-regular Redwood launch job: " + filename)
        job = plistlib.loads(volume.inode(ino).contents())
        label = job.get("Label")
        require(isinstance(label, str) and label, "bad Redwood launch job label")
        keys = job.get("MachServices", {})
        require(isinstance(keys, (dict, list)), "unexpected Redwood MachServices type")
        names = [filename, label, job.get("Program", ""), *job.get("ProgramArguments", []), *keys]
        require(not any(isinstance(v, str) and OFF.search(v) for v in names),
                "diagnostic or SSH job still present in Redwood: " + filename)
        labels.append(label)
    require("com.hakios.jbseed" in labels, "ordinary Redwood jobs missing")
    return len(labels)


def audit_root(src, root):
    sys.path.insert(0, str(src / "tools/apfs"))
    from apfs import Container, pick_volume
    apfs = Container(str(root))
    try:
        vol = pick_volume(apfs, "redwood")
        count = job_labels(vol)
        for path in ("/bin/p1596-ssh-ready", "/var/root/.ssh/authorized_keys",
                     "/var/root/.ssh/ssh_host_ed25519_key"):
            require(vol.lookup(path) is None, "diagnostic SSH file unexpectedly packaged: " + path)
        runtime = vol.lookup("/lib/libmetal2vulkan.dylib")
        require(runtime is not None, "Redwood Metal runtime missing")
        inode = vol.inode(runtime[0])
        require(stat.S_ISREG(inode.mode) and RUNTIME.encode() in inode.contents(),
                "unexpected Metal runtime in BOOT Redwood")
        return count
    finally:
        apfs.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kernel_src", type=Path)
    parser.add_argument("kernel", type=Path)
    parser.add_argument("root", type=Path)
    parser.add_argument("boot", type=Path)
    parser.add_argument("receipt", type=Path)
    parser.add_argument("installer_sha")
    args = parser.parse_args()
    try:
        require(re.fullmatch("[0-9a-f]{40}", args.installer_sha), "installer SHA malformed")
        jobs = audit_root(args.kernel_src, args.root)
        audit_boot(args.boot, args.kernel, args.root)
        receipt = dict(version=1, profile="P1596_THERMAL_BOOT_ONLY", device="starlte",
                       reference_ci=50508572341, reference_installer=BASE_INSTALLER,
                       kernel_commit=KERNEL_SHA, packaging_commit=PACKAGING_SHA,
                       installer_commit=args.installer_sha, runtime=RUNTIME,
                       boot_write_target="BOOT", installer_zip=False,
                       existing_system_required=True, userdata_format_payload=False,
                       crash_diagnostics=False, bundled_ssh=False,
                       root_jobs_checked=jobs, boot_args=LOCKED_ARGS,
                       scope="verified_host_boot_payload_and_image_jobs_not_device_runtime",
                       boot_sha256=digest(args.boot), root_sha256=digest(args.root),
                       kernel_sha256=digest(args.kernel))
        args.receipt.write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf8")
        print(f"PASS P1596 BOOT-only payload: kernel, root, {jobs} Redwood jobs, runtime, locked boot args")
    except (ValueError, OSError, plistlib.InvalidFileException) as exc:
        parser.exit(1, f"thermal BOOT audit: {exc}\n")


if __name__ == "__main__":
    main()
