#!/usr/bin/env python3
"""Small local fixtures. Never access a phone, USERDATA, or a real installer."""
import hashlib
import importlib.util
import os
from pathlib import Path
import plistlib
import shutil
import stat
import struct
import subprocess
import tempfile
import sys
from types import SimpleNamespace
import unittest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("audit", HERE / "p1596-thermal-boot-audit.py")
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)


def item(name, data):
    return struct.pack("<16sII", name, len(data), 0) + data + b"\0" * (-len(data) % 16)


def image(kernel, root, args=audit.LOCKED_ARGS, *, extra=b"", repeat=False, epoch=0):
    body = (item(b"loader.efi", b"fake loader") + item(b"kernel", kernel) +
            item(b"ramdisk", root) + item(b"cmdline", (f"loader_return_after=0 epoch={epoch} " +
                 args).encode("ascii") + b"\0") + extra + b"\0" * 24)
    payload = b"XNUP" + struct.pack("<I", len(body)) + body
    return b"ANDROID!" + bytes(2048) + payload * (2 if repeat else 1)


class FakeVolume:
    def __init__(self, jobs, files=None):
        self.jobs = jobs
        self.files = files or {}

    def lookup(self, path):
        if path == "/LaunchDaemons":
            return (2, 4)
        if path in self.files:
            return (1000, self.files[path][0])
        return None

    def dir_entries(self, fid):
        return [(j[0], i, j[2]) for i, j in enumerate(self.jobs)]

    def inode(self, fid):
        if fid == 1000:
            entry_type, mode, data = next(iter(self.files.values()))
            return SimpleNamespace(mode=mode, contents=lambda: data)
        return SimpleNamespace(contents=lambda: plistlib.dumps(self.jobs[fid][1]))


class TestThermalBoot(unittest.TestCase):
    def test_boot_payload_and_refusals(self):
        with tempfile.TemporaryDirectory(prefix="thermal-boot-fixtures-") as d:
            k, root, boot = (Path(d, name) for name in ("kernel", "root", "boot.img"))
            k.write_bytes(b"the exact kernel")
            root.write_bytes(b"the audited Redwood ramdisk")
            inp = (k.read_bytes(), root.read_bytes())
            boot.write_bytes(image(*inp, epoch=1797991234))
            self.assertEqual(audit.audit_boot(boot, k, root), 1797991234)
            variants = (
                image(b"other", inp[1]),
                image(inp[0], b"other"),
                image(*inp, args=audit.LOCKED_ARGS.replace("ufs_write=1", "ufs_write=0")),
                image(*inp, args=audit.LOCKED_ARGS.replace("c68=1", "c68=0")),
                image(*inp, args=audit.LOCKED_ARGS.replace("p1278=2", "p1278=1")),
                image(*inp, extra=item(b"checkpoint", b"1\0")),
                image(*inp, repeat=True),
                b"ZIP format-userdata",
            )
            for bad in variants:
                boot.write_bytes(bad)
                with self.assertRaises(ValueError):
                    audit.audit_boot(boot, k, root)

    def test_root_excludes_services_by_label_executable_and_mach_service(self):
        good = ("com.hakios.jbseed.plist", {"Label": "com.hakios.jbseed"}, 8)
        self.assertEqual(audit.job_labels(FakeVolume([good])), 1)
        for label in ("com.apple.ReportCrash", "com.apple.osanalytics.osanalyticshelper",
                      "com.hakios.sshd", "com.openssh.sshd"):
            bad = ("not-the-label.plist", {"Label": label}, 8)
            with self.assertRaises(ValueError):
                audit.job_labels(FakeVolume([good, bad]))
        for bad in (
            ("appears-safe.plist", {"Label": "safe", "ProgramArguments": ["/redwood/bin/p1596-ssh-ready"]}, 8),
            ("appears-safe.plist", {"Label": "safe", "MachServices": {"com.apple.ReportCrash": True}}, 8),
            ("symlink.plist", {"Label": "other"}, 10),
        ):
            with self.assertRaises(ValueError):
                audit.job_labels(FakeVolume([good, bad]))

    def test_profiler_dylib_audit_unit(self):
        with tempfile.TemporaryDirectory(prefix="profiler-dylib-unit-") as d:
            p = Path(d) / "libhakios.profiler.dylib"
            blob = (
                struct.pack("<IIII", 0xFEEDFACF, 0x0100000C, 0, 6)
                + bytes(16)
                + b"p1598-cache: op=fulfilled\0"
                + b"P" * 1024
            )
            p.write_bytes(blob)
            sha = hashlib.sha256(blob).hexdigest()

            vol_ok = FakeVolume([], {audit.ROOT_PROFILER: (8, stat.S_IFREG | 0o755, blob)})
            meta = audit.prove_profiler_dylib(vol_ok, p)
            self.assertEqual(meta, {"path": "/redwood/lib/libhakios.profiler.dylib", "type": "regular", "size": len(blob), "sha256": sha})

            # Symlink must be rejected
            vol_sym = FakeVolume([], {audit.ROOT_PROFILER: (10, stat.S_IFLNK | 0o777, b"/usr/local/redwood/lib/libhakios.profiler.dylib")})
            with self.assertRaisesRegex(ValueError, "missing regular profiler dylib"):
                audit.prove_profiler_dylib(vol_sym, p)

            # Mutated byte in ramdisk must be rejected
            vol_bad = FakeVolume([], {audit.ROOT_PROFILER: (8, stat.S_IFREG | 0o755, blob[:-1] + b"X")})
            with self.assertRaisesRegex(ValueError, "bytes differ"):
                audit.prove_profiler_dylib(vol_bad, p)

            # Missing witness must be rejected
            p_nowit = Path(d) / "nowit.dylib"
            p_nowit.write_bytes(struct.pack("<IIII", 0xFEEDFACF, 0x0100000C, 0, 6) + bytes(64))
            with self.assertRaisesRegex(ValueError, "missing expected witness"):
                audit.prove_profiler_dylib(vol_ok, p_nowit)
            # P1600 extra witness: passes when both p1598-cache: and p1600-freshness: exist, rejects if p1600 missing
            with self.assertRaisesRegex(ValueError, "missing expected witness: p1600-freshness:"):
                audit.prove_profiler_dylib(vol_ok, p, witness=(audit.PROFILER_WITNESS, audit.P1600_WITNESS))
            blob_p1600 = blob + b"p1600-freshness: status=ACTIVE\0"
            p_p1600 = Path(d) / "libhakios.profiler.p1600.dylib"
            p_p1600.write_bytes(blob_p1600)
            vol_p1600 = FakeVolume([], {audit.ROOT_PROFILER: (8, stat.S_IFREG | 0o755, blob_p1600)})
            meta_p1600 = audit.prove_profiler_dylib(vol_p1600, p_p1600, witness=(audit.PROFILER_WITNESS, audit.P1600_WITNESS))
            self.assertEqual(meta_p1600["size"], len(blob_p1600))

            # Non-Mach-O must be rejected
            p_raw = Path(d) / "notmacho.dylib"
            p_raw.write_bytes(b"NOT_MACHO" + b"p1598-cache:" + bytes(64))
            with self.assertRaisesRegex(ValueError, "not an arm64 Mach-O dylib"):
                audit.prove_profiler_dylib(vol_ok, p_raw)

    def test_sb_dylib_audit_unit(self):
        with tempfile.TemporaryDirectory(prefix="sb-dylib-unit-") as d:
            p = Path(d) / "libhakios.sb.dylib"
            blob = (
                struct.pack("<IIII", 0xFEEDFACF, 0x0100000C, 0, 6)
                + bytes(16)
                + b"p1599-poster-prewarm-v2: hook active\0"
                + b"S" * 1024
            )
            p.write_bytes(blob)
            sha = hashlib.sha256(blob).hexdigest()

            vol_ok = FakeVolume([], {audit.ROOT_SB: (8, stat.S_IFREG | 0o755, blob)})
            meta = audit.prove_sb_dylib(vol_ok, p)
            self.assertEqual(meta, {"path": "/redwood/lib/libhakios.sb.dylib", "type": "regular", "size": len(blob), "sha256": sha})

            vol_sym = FakeVolume([], {audit.ROOT_SB: (10, stat.S_IFLNK | 0o777, b"/usr/local/redwood/lib/libhakios.sb.dylib")})
            with self.assertRaisesRegex(ValueError, "missing regular SpringBoard dylib"):
                audit.prove_sb_dylib(vol_sym, p)

            vol_bad = FakeVolume([], {audit.ROOT_SB: (8, stat.S_IFREG | 0o755, blob[:-1] + b"X")})
            with self.assertRaisesRegex(ValueError, "bytes differ"):
                audit.prove_sb_dylib(vol_bad, p)

            p_nowit = Path(d) / "nowit.dylib"
            p_nowit.write_bytes(struct.pack("<IIII", 0xFEEDFACF, 0x0100000C, 0, 6) + bytes(64))
            with self.assertRaisesRegex(ValueError, "missing expected witness"):
                audit.prove_sb_dylib(vol_ok, p_nowit)
            # P1601 extra SB witness: passes when both p1599-poster-prewarm-v2: and p1601-clock-idle: exist
            with self.assertRaisesRegex(ValueError, "missing expected witness: p1601-clock-idle:"):
                audit.prove_sb_dylib(vol_ok, p, witness=(audit.SB_WITNESS, audit.P1601_SB_WITNESS))
            blob_p1601 = blob + b"p1601-clock-idle: active\0"
            p_p1601 = Path(d) / "libhakios.sb.p1601.dylib"
            p_p1601.write_bytes(blob_p1601)
            vol_p1601 = FakeVolume([], {audit.ROOT_SB: (8, stat.S_IFREG | 0o755, blob_p1601)})
            meta_p1601 = audit.prove_sb_dylib(vol_p1601, p_p1601, witness=(audit.SB_WITNESS, audit.P1601_SB_WITNESS))
            self.assertEqual(meta_p1601["size"], len(blob_p1601))

            p_raw = Path(d) / "notmacho.dylib"
            p_raw.write_bytes(b"NOT_MACHO" + b"p1599-poster-prewarm-v2:" + bytes(64))
            with self.assertRaisesRegex(ValueError, "not an arm64 Mach-O dylib"):
                audit.prove_sb_dylib(vol_ok, p_raw)

    def test_gnssd_bin_audit_unit(self):
        with tempfile.TemporaryDirectory(prefix="gnssd-bin-unit-") as d:
            p = Path(d) / "gnssd"
            blob = (
                struct.pack("<IIII", 0xFEEDFACF, 0x0100000C, 0, 2)
                + bytes(16)
                + b"p1567-cache: ok\0p1602-gnss: engine_off\0"
                + b"G" * 512
            )
            p.write_bytes(blob)
            sha = hashlib.sha256(blob).hexdigest()
            vol_ok = FakeVolume([], {audit.ROOT_GNSSD: (8, stat.S_IFREG | 0o755, blob)})
            meta = audit.prove_gnssd_bin(vol_ok, p)
            self.assertEqual(meta, {"path": "/redwood/bin/gnssd", "type": "regular", "size": len(blob), "sha256": sha})
            p_nowit = Path(d) / "gnssd_old"
            p_nowit.write_bytes(struct.pack("<IIII", 0xFEEDFACF, 0x0100000C, 0, 2) + b"p1567-cache:" + bytes(64))
            with self.assertRaisesRegex(ValueError, "missing expected witness: p1602-gnss:"):
                audit.prove_gnssd_bin(vol_ok, p_nowit)

    @unittest.skipUnless(os.environ.get("P1596_TEST_KERNEL"), "needs pinned APFS builder and reader")
    def test_exact_split_layout_and_runtime_bytes_in_real_compressed_apfs(self):
        kernel_src = Path(os.environ["P1596_TEST_KERNEL"]).resolve()
        with tempfile.TemporaryDirectory(prefix="thermal-split-apfs-") as td:
            p = Path(td)
            red, sysroot, linked = (p / name for name in ("redwood", "sysroot", "linked"))
            (red / "LaunchDaemons").mkdir(parents=True)
            (red / "LaunchDaemons/com.hakios.jbseed.plist").write_bytes(
                plistlib.dumps({"Label": "com.hakios.jbseed"}))
            red_link = red / audit.ROOT_RUNTIME.lstrip("/")
            red_link.parent.mkdir()
            red_link.symlink_to(audit.SYSTEM_RUNTIME)
            prof_blob = (
                struct.pack("<IIII", 0xFEEDFACF, 0x0100000C, 0, 6)
                + bytes(16)
                + b"p1598-cache: ok\0"
                + b"Q" * 2048
            )
            prof_built = p / "libhakios.profiler.dylib"
            prof_built.write_bytes(prof_blob)
            prof_in_red = red / audit.ROOT_PROFILER.lstrip("/")
            prof_in_red.write_bytes(prof_blob)
            sb_blob = (
                struct.pack("<IIII", 0xFEEDFACF, 0x0100000C, 0, 6)
                + bytes(16)
                + b"p1599-poster-prewarm-v2: ok\0"
                + b"S" * 2048
            )
            sb_built = p / "libhakios.sb.dylib"
            sb_built.write_bytes(sb_blob)
            sb_in_red = red / audit.ROOT_SB.lstrip("/")
            sb_in_red.write_bytes(sb_blob)
            launch = sysroot / "System/Library/LaunchDaemons"
            launch.parent.mkdir(parents=True)
            launch.symlink_to("/redwood/LaunchDaemons")
            paired = sysroot / audit.SYSTEM_RUNTIME.lstrip("/")
            paired.parent.mkdir(parents=True)
            linked.mkdir()
            # The same kind of large (>4 MiB) entry that build.sh displaces
            # into SYSTEM. Compression is enabled as it is in production.
            blob = (struct.pack("<IIII", 0xFEEDFACF, 0x0100000C, 0, 6) +
                    bytes(16) + audit.RUNTIME.encode() + b"\0" + b"F" * (5 << 20))
            linked_dylib = linked / "libmetal2vulkan.dylib"
            linked_dylib.write_bytes(blob)
            paired.write_bytes(blob)
            (linked / "built-from").write_text(audit.RUNTIME + "\n")
            sha = hashlib.sha256(blob).hexdigest()
            proof = linked / "p1573-alignment-proof"
            proof.write_text("16 " + sha + "\n")
            boot_apfs, companion_apfs = p / "root.apfs", p / "system.apfs"

            def pack(out, name, root):
                result = subprocess.run([sys.executable, str(kernel_src / "tools/apfs/mkapfs.py"),
                                         "-z", "-o", str(out), name + "=" + str(root)],
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
            def verify():
                return audit.audit_root(kernel_src, boot_apfs, companion_apfs, linked)

            pack(boot_apfs, "redwood", red)
            pack(companion_apfs, "System", sysroot)
            self.assertEqual(verify(), (1, sha))
            prof_meta = audit.audit_profiler_in_root(kernel_src, boot_apfs, prof_built)
            self.assertEqual(prof_meta["sha256"], hashlib.sha256(prof_blob).hexdigest())
            self.assertEqual(prof_meta["type"], "regular")
            # Symlinking profiler dylib in BOOT ramdisk must fail
            prof_in_red.unlink()
            prof_in_red.symlink_to("/usr/local/redwood/lib/libhakios.profiler.dylib")
            pack(boot_apfs, "redwood", red)
            with self.assertRaisesRegex(ValueError, "missing regular profiler dylib"):
                audit.audit_profiler_in_root(kernel_src, boot_apfs, prof_built)
            prof_in_red.unlink()
            prof_in_red.write_bytes(prof_blob[:-1] + b"Z")
            pack(boot_apfs, "redwood", red)
            with self.assertRaisesRegex(ValueError, "bytes differ"):
                audit.audit_profiler_in_root(kernel_src, boot_apfs, prof_built)
            prof_in_red.write_bytes(prof_blob)
            pack(boot_apfs, "redwood", red)
            sb_meta = audit.audit_sb_in_root(kernel_src, boot_apfs, sb_built)
            self.assertEqual(sb_meta["sha256"], hashlib.sha256(sb_blob).hexdigest())
            self.assertEqual(sb_meta["type"], "regular")
            sb_in_red.unlink()
            sb_in_red.symlink_to("/usr/local/redwood/lib/libhakios.sb.dylib")
            pack(boot_apfs, "redwood", red)
            with self.assertRaisesRegex(ValueError, "missing regular SpringBoard dylib"):
                audit.audit_sb_in_root(kernel_src, boot_apfs, sb_built)
            sb_in_red.unlink()
            sb_in_red.write_bytes(sb_blob[:-1] + b"Z")
            pack(boot_apfs, "redwood", red)
            with self.assertRaisesRegex(ValueError, "bytes differ"):
                audit.audit_sb_in_root(kernel_src, boot_apfs, sb_built)
            sb_in_red.write_bytes(sb_blob)
            pack(boot_apfs, "redwood", red)
            # Preserve the correct embedded runtime string, but mutate a byte.
            # This must not pass, irrespective of the build-ID string.
            paired.write_bytes(blob[:-1] + b"X")
            pack(companion_apfs, "System", sysroot)
            with self.assertRaisesRegex(ValueError, "differ from the linked runtime"):
                verify()
            paired.write_bytes(blob)
            launch.unlink()
            launch.symlink_to("/var/previous-launch-jobs")
            pack(companion_apfs, "System", sysroot)
            with self.assertRaisesRegex(ValueError, "unexpected symlink target"):
                verify()
            launch.unlink()
            launch.symlink_to("/redwood/LaunchDaemons")
            pack(companion_apfs, "System", sysroot)
            red_link.unlink()
            red_link.symlink_to("/var/untrusted/libmetal2vulkan.dylib")
            pack(boot_apfs, "redwood", red)
            with self.assertRaisesRegex(ValueError, "unexpected symlink target"):
                verify()
            red_link.unlink()
            red_link.symlink_to(audit.SYSTEM_RUNTIME)
            pack(boot_apfs, "redwood", red)
            proof.write_text("16 " + "0" * 64)
            with self.assertRaisesRegex(ValueError, "does not match its alignment proof"):
                verify()

    @unittest.skipUnless(shutil.which("bash") and os.name == "posix", "requires POSIX bash")
    def test_runner_produces_only_boot_with_the_original_packer_boot_arguments(self):
        with tempfile.TemporaryDirectory(prefix="thermal-runner-fixtures-") as td:
            d = Path(td)
            mk = d / "k/devices/starlte/mkimage.sh"
            mk.parent.mkdir(parents=True)
            mk.write_text("""#!/bin/bash
set -eu
printf '%s\n' "$@" > "$THERMAL_FIXTURE/arguments"
test "$1" = -q && test "$2" = -o
printf fixture > "$3"
""")
            mk.chmod(0o755)
            bin_dir = d / "bin"
            bin_dir.mkdir()
            git = bin_dir / "git"
            git.write_text("#!/bin/bash\ncase $2 in */k) echo " + audit.KERNEL_SHA +
                           ";; */pkg) echo " + audit.PACKAGING_SHA + ";; *) exit 1;; esac\n")
            git.chmod(0o755)
            env = dict(os.environ, THERMAL_FIXTURE=td, PATH=str(bin_dir) + ":" + os.environ["PATH"])
            boot, log = d / "scion-starlte-thermal-boot-only.img", d / "boot.log"
            cmd = ["bash", str(HERE / "p1596-thermal-boot.sh"), td, str(boot)]
            extra = "shub=6 bt=7 fps_log=1 c68=1"
            subprocess.run([*cmd, extra, str(log)], env=env, check=True)
            args = (d / "arguments").read_text().splitlines()
            self.assertEqual(args, ["-q", "-o", str(boot), "-k", td + "/kernels/kernel-starlte",
                                    "-r", td + "/k/userland/root.apfs", "-s", "0",
                                    "ufs_write=1", "var_hfs=ufs_USERDATA_data",
                                    "system_apfs=ufs_SYSTEM", *extra.split()])
            self.assertEqual(boot.read_bytes(), b"fixture")
            self.assertFalse(list(d.glob("*.zip")))
            for unwanted in ("ufs_write=0", "var_hfs=other", "system_apfs=ufs_USERDATA",
                             "loader_return_after=30", "epoch=0", "-U"):
                r = subprocess.run([*cmd, extra + " " + unwanted, str(log)], env=env)
                self.assertNotEqual(r.returncode, 0)


if __name__ == "__main__":
    unittest.main()
