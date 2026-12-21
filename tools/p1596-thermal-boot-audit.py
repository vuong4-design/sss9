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
ROOT_RUNTIME = "/lib/libmetal2vulkan.dylib"
SYSTEM_RUNTIME = "/usr/local/redwood" + ROOT_RUNTIME
ROOT_PROFILER = "/lib/libhakios.profiler.dylib"
PROFILER_WITNESS = b"p1598-cache:"
P1600_WITNESS = b"p1600-freshness:"
ROOT_SB = "/lib/libhakios.sb.dylib"
SB_WITNESS = b"p1599-poster-prewarm-v2:"
P1601_SB_WITNESS = b"p1601-clock-idle:"
ROOT_GNSSD = "/bin/gnssd"
GNSSD_WITNESSES = (b"p1567-cache:", b"p1602-gnss:")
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
        m = re.fullmatch(rb"loader_return_after=0 epoch=([0-9]+) (.*)\0", data[a:b])
        require(m and m[2].decode("ascii") == LOCKED_ARGS, "BOOT arguments differ from #26")
        return int(m[1])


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


def require_link(volume, name, expected):
    link = volume.lookup(name)
    require(link is not None and link[1] == 10, "missing symlink: " + name)
    inode = volume.inode(link[0])
    require(stat.S_ISLNK(inode.mode) and inode.symlink_target_bytes() == expected.encode(),
            "unexpected symlink target: " + name)


def prove_regular_dylib(volume, built_dylib, root_path, label, witness):
    data = built_dylib.read_bytes()
    require(
        len(data) >= 32
        and struct.unpack_from("<IIII", data)[:2] == (0xFEEDFACF, 0x0100000C)
        and struct.unpack_from("<I", data, 12)[0] == 6,
        f"built {label} dylib is not an arm64 Mach-O dylib",
    )
    if witness:
        witnesses = witness if isinstance(witness, (tuple, list)) else (witness,)
        for w in witnesses:
            require(w in data, f"built {label} dylib missing expected witness: {w.decode('ascii', 'replace')}")
    sha = hashlib.sha256(data).hexdigest()
    entry = volume.lookup(root_path)
    require(entry is not None and entry[1] == 8, f"missing regular {label} dylib in BOOT ramdisk: " + root_path)
    inode = volume.inode(entry[0])
    require(stat.S_ISREG(inode.mode), f"BOOT ramdisk {label} dylib is not a regular file")
    ramdisk_bytes = inode.contents()
    require(
        hashlib.sha256(ramdisk_bytes).hexdigest() == sha,
        f"BOOT ramdisk {label} dylib bytes differ from built dylib",
    )
    return {
        "path": "/redwood" + root_path,
        "type": "regular",
        "size": len(data),
        "sha256": sha,
    }


def prove_profiler_dylib(volume, profiler_dylib, witness=PROFILER_WITNESS):
    return prove_regular_dylib(volume, profiler_dylib, ROOT_PROFILER, "profiler", witness)


def prove_sb_dylib(volume, sb_dylib, witness=SB_WITNESS):
    return prove_regular_dylib(volume, sb_dylib, ROOT_SB, "SpringBoard", witness)


def prove_gnssd_bin(volume, gnssd_bin, witness=GNSSD_WITNESSES):
    require(gnssd_bin.is_file(), f"built gnssd binary missing: {gnssd_bin}")
    data = gnssd_bin.read_bytes()
    require(
        len(data) >= 32 and struct.unpack_from("<IIII", data)[:2] == (0xFEEDFACF, 0x0100000C) and struct.unpack_from("<I", data, 12)[0] == 2,
        "built gnssd binary is not an arm64 Mach-O executable",
    )
    witnesses = witness if isinstance(witness, (tuple, list)) else (witness,)
    for w in witnesses:
        require(w in data, f"built gnssd binary missing expected witness: {w.decode('ascii', 'replace')}")
    sha = hashlib.sha256(data).hexdigest()
    entry = volume.lookup(ROOT_GNSSD)
    require(entry is not None and entry[1] == 8, "missing regular gnssd binary in BOOT ramdisk: " + ROOT_GNSSD)
    inode = volume.inode(entry[0])
    require(stat.S_ISREG(inode.mode), "BOOT ramdisk gnssd binary is not a regular file")
    require(hashlib.sha256(inode.contents()).hexdigest() == sha, "BOOT ramdisk gnssd binary bytes differ from built binary")
    return {"path": "/redwood" + ROOT_GNSSD, "type": "regular", "size": len(data), "sha256": sha}


def prove_runtime(system, linked_dir):
    # Check the actual CI-built dylib, not just a string in its build log.
    # Also tie the exact binary to the pre-existing linked alignment proof.
    linked = linked_dir / "libmetal2vulkan.dylib"
    require((linked_dir / "built-from").read_text(encoding="ascii").strip() == RUNTIME,
            "linked Metal source build ID differs from #26")
    data = linked.read_bytes()
    require(len(data) >= 32 and struct.unpack_from("<IIII", data)[:2] == (0xFEEDFACF, 0x0100000C)
            and struct.unpack_from("<I", data, 12)[0] == 6, "linked Metal is not an arm64 Mach-O dylib")
    require(RUNTIME.encode() + b"\0" in data, "linked Metal runtime ID missing from the dylib")
    sha = hashlib.sha256(data).hexdigest()
    require((linked_dir / "p1573-alignment-proof").read_text(encoding="ascii").split() == ["16", sha],
            "linked Metal dylib does not match its alignment proof")
    require_link(system, "/System/Library/LaunchDaemons", "/redwood/LaunchDaemons")
    entry = system.lookup(SYSTEM_RUNTIME)
    require(entry is not None and entry[1] == 8, "missing regular Metal runtime in companion SYSTEM")
    inode = system.inode(entry[0])
    require(stat.S_ISREG(inode.mode), "companion SYSTEM Metal runtime is not a regular file")
    require(hashlib.sha256(inode.contents()).hexdigest() == sha,
            "companion SYSTEM Metal bytes differ from the linked runtime")
    return sha


def audit_root(src, root, system, linked_dir):
    sys.path.insert(0, str(src / "tools/apfs"))
    from apfs import Container, pick_volume
    apfs = Container(str(root))
    try:
        vol = pick_volume(apfs, "redwood")
        count = job_labels(vol)
        for path in ("/bin/p1596-ssh-ready", "/var/root/.ssh/authorized_keys",
                     "/var/root/.ssh/ssh_host_ed25519_key"):
            require(vol.lookup(path) is None, "diagnostic SSH file unexpectedly packaged: " + path)
        # The pinned build moves files larger than 4 MiB out of root.apfs.
        # BOOT should contain the exact link, not an embedded runtime.
        require_link(vol, ROOT_RUNTIME, SYSTEM_RUNTIME)
    finally:
        apfs.close()
    # The companion APFS is built for audit only; it is not an artifact or
    # a check of the user's installed SYSTEM. Keep the verified #26 SYSTEM.
    companion = Container(str(system))
    try:
        return count, prove_runtime(pick_volume(companion, "System"), linked_dir)
    finally:
        companion.close()


def audit_profiler_in_root(src, root, profiler_dylib, witness=PROFILER_WITNESS):
    sys.path.insert(0, str(src / "tools/apfs"))
    from apfs import Container, pick_volume
    apfs = Container(str(root))
    try:
        vol = pick_volume(apfs, "redwood")
        return prove_profiler_dylib(vol, profiler_dylib, witness=witness)
    finally:
        apfs.close()


def audit_sb_in_root(src, root, sb_dylib, witness=SB_WITNESS):
    sys.path.insert(0, str(src / "tools/apfs"))
    from apfs import Container, pick_volume
    apfs = Container(str(root))
    try:
        vol = pick_volume(apfs, "redwood")
        return prove_sb_dylib(vol, sb_dylib, witness=witness)
    finally:
        apfs.close()


def audit_gnssd_in_root(src, root, gnssd_bin, witness=GNSSD_WITNESSES):
    sys.path.insert(0, str(src / "tools/apfs"))
    from apfs import Container, pick_volume
    apfs = Container(str(root))
    try:
        vol = pick_volume(apfs, "redwood")
        return prove_gnssd_bin(vol, gnssd_bin, witness=witness)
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
    parser.add_argument("--system-companion", required=True, type=Path)
    parser.add_argument("--linked-metal", required=True, type=Path)
    parser.add_argument("--profiler-dylib", type=Path, default=None)
    parser.add_argument("--profiler-extra-witness", action="append", default=[])
    parser.add_argument("--sb-dylib", type=Path, default=None)
    parser.add_argument("--sb-extra-witness", action="append", default=[])
    parser.add_argument("--gnssd-bin", type=Path, default=None)
    parser.add_argument("--kernel-sha", default=KERNEL_SHA)
    parser.add_argument("--profile", default="P1596_THERMAL_BOOT_ONLY")
    args = parser.parse_args()
    try:
        require(re.fullmatch("[0-9a-f]{40}", args.installer_sha), "installer SHA malformed")
        require(re.fullmatch("[0-9a-f]{40}", args.kernel_sha), "kernel SHA malformed")
        jobs, runtime_sha = audit_root(args.kernel_src, args.root, args.system_companion, args.linked_metal)
        profiler_meta = None
        if args.profiler_dylib is not None:
            prof_witness = (PROFILER_WITNESS,) + tuple(w.encode("ascii") for w in args.profiler_extra_witness)
            profiler_meta = audit_profiler_in_root(args.kernel_src, args.root, args.profiler_dylib, witness=prof_witness)
        sb_meta = None
        if args.sb_dylib is not None:
            sb_witness = (SB_WITNESS,) + tuple(w.encode("ascii") for w in args.sb_extra_witness)
            sb_meta = audit_sb_in_root(args.kernel_src, args.root, args.sb_dylib, witness=sb_witness)
        gnssd_meta = None
        if args.gnssd_bin is not None:
            gnssd_meta = audit_gnssd_in_root(args.kernel_src, args.root, args.gnssd_bin)
        boot_epoch = audit_boot(args.boot, args.kernel, args.root)
        receipt = dict(version=1, profile=args.profile, device="starlte",
                       reference_ci=50508572341, reference_installer=BASE_INSTALLER,
                       kernel_commit=args.kernel_sha, packaging_commit=PACKAGING_SHA,
                       installer_commit=args.installer_sha, runtime=RUNTIME,
                       boot_write_target="BOOT", installer_zip=False,
                       existing_system_required=True, userdata_format_payload=False,
                       crash_diagnostics=False, bundled_ssh=False,
                       root_jobs_checked=jobs, boot_epoch=boot_epoch, boot_args=LOCKED_ARGS,
                       runtime_boot_symlink=SYSTEM_RUNTIME,
                       companion_system_runtime_sha256=runtime_sha,
                       companion_system_packaged=False,
                       scope="verified_host_boot_jobs_and_runtime_link_on_ci_companion_not_installed_device_system",
                       boot_sha256=digest(args.boot), root_sha256=digest(args.root),
                       kernel_sha256=digest(args.kernel))
        if profiler_meta is not None:
            receipt["profiler_dylib_path"] = profiler_meta["path"]
            receipt["profiler_dylib_type"] = profiler_meta["type"]
            receipt["profiler_dylib_size"] = profiler_meta["size"]
            receipt["profiler_dylib_sha256"] = profiler_meta["sha256"]
            if args.profiler_extra_witness:
                receipt["profiler_extra_witnesses"] = list(args.profiler_extra_witness)
        if sb_meta is not None:
            receipt["sb_dylib_path"] = sb_meta["path"]
            receipt["sb_dylib_type"] = sb_meta["type"]
            receipt["sb_dylib_size"] = sb_meta["size"]
            receipt["sb_dylib_sha256"] = sb_meta["sha256"]
            if args.sb_extra_witness:
                receipt["sb_extra_witnesses"] = list(args.sb_extra_witness)
        if gnssd_meta is not None:
            receipt["gnssd_bin_path"] = gnssd_meta["path"]
            receipt["gnssd_bin_type"] = gnssd_meta["type"]
            receipt["gnssd_bin_size"] = gnssd_meta["size"]
            receipt["gnssd_bin_sha256"] = gnssd_meta["sha256"]
        args.receipt.write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf8")
        print(f"PASS P1596 BOOT-only payload: kernel, root, {jobs} Redwood jobs, epoch={boot_epoch}, locked boot args")
        print(f"PASS P1596 Metal BOOT symlink and CI companion SYSTEM bytes: {RUNTIME} sha256={runtime_sha}; SYSTEM is not packaged")
        if profiler_meta is not None:
            extra_s = f" extra_witnesses={','.join(args.profiler_extra_witness)}" if args.profiler_extra_witness else ""
            print(f"PASS P1598 BOOT ramdisk profiler dylib: {profiler_meta['path']} type={profiler_meta['type']} size={profiler_meta['size']} sha256={profiler_meta['sha256']}{extra_s}")
        if sb_meta is not None:
            sb_extra_s = f" extra_witnesses={','.join(args.sb_extra_witness)}" if args.sb_extra_witness else ""
            print(f"PASS P1599 BOOT ramdisk SpringBoard dylib: {sb_meta['path']} type={sb_meta['type']} size={sb_meta['size']} sha256={sb_meta['sha256']}{sb_extra_s}")
        if gnssd_meta is not None:
            print(f"PASS P1602 BOOT ramdisk gnssd binary: {gnssd_meta['path']} type={gnssd_meta['type']} size={gnssd_meta['size']} sha256={gnssd_meta['sha256']}")
    except (ValueError, OSError, plistlib.InvalidFileException) as exc:
        parser.exit(1, f"thermal BOOT audit: {exc}\n")


if __name__ == "__main__":
    main()
