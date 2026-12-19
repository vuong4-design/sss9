#!/usr/bin/env python3
"""Small local fixtures. Never access a phone, USERDATA, or a real installer."""
import importlib.util
import os
from pathlib import Path
import plistlib
import shutil
import struct
import subprocess
import tempfile
from types import SimpleNamespace
import unittest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("audit", HERE / "p1596-thermal-boot-audit.py")
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)


def item(name, data):
    return struct.pack("<16sII", name, len(data), 0) + data + b"\0" * (-len(data) % 16)


def image(kernel, root, args=audit.LOCKED_ARGS, *, extra=b"", repeat=False):
    body = (item(b"loader.efi", b"fake loader") + item(b"kernel", kernel) +
            item(b"ramdisk", root) + item(b"cmdline", ("loader_return_after=0 epoch=0 " +
                 args).encode("ascii") + b"\0") + extra + b"\0" * 24)
    payload = b"XNUP" + struct.pack("<I", len(body)) + body
    return b"ANDROID!" + bytes(2048) + payload * (2 if repeat else 1)


class FakeVolume:
    def __init__(self, jobs):
        self.jobs = jobs

    def lookup(self, path):
        return (2, 4) if path == "/LaunchDaemons" else None

    def dir_entries(self, fid):
        return [(j[0], i, j[2]) for i, j in enumerate(self.jobs)]

    def inode(self, fid):
        return SimpleNamespace(contents=lambda: plistlib.dumps(self.jobs[fid][1]))


class TestThermalBoot(unittest.TestCase):
    def test_boot_payload_and_refusals(self):
        with tempfile.TemporaryDirectory(prefix="thermal-boot-fixtures-") as d:
            k, root, boot = (Path(d, name) for name in ("kernel", "root", "boot.img"))
            k.write_bytes(b"the exact kernel")
            root.write_bytes(b"the audited Redwood ramdisk")
            inp = (k.read_bytes(), root.read_bytes())
            boot.write_bytes(image(*inp))
            audit.audit_boot(boot, k, root)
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
