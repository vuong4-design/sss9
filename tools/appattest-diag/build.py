"""Build the standalone S9Check IPA and portable Python report comparator."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import struct
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

HERE = Path(__file__).resolve().parent
OUT = HERE / "build"
APP = "S9Check"
BUNDLE = "org.hakios.tools.s9check"
VERSION = "1.4"
SOURCES = ("main.m", "AppLog.m", "AttestProbe.m", "CloudCheck.m", "CloudLog.m", "KeychainCheck.m",
           "CloudSync.m", "Report.m", "History.m", "HistoryView.m")
PLIST = dict(CFBundleIdentifier=BUNDLE, CFBundleExecutable=APP, CFBundleName=APP,
             CFBundleDisplayName="S9 Check", CFBundlePackageType="APPL",
             CFBundleShortVersionString=VERSION, CFBundleVersion="5",
             S9CloudKitProvisioned=False,
             CFBundleDevelopmentRegion="vi", CFBundleInfoDictionaryVersion="6.0",
             LSRequiresIPhoneOS=True, MinimumOSVersion="16.5", UIDeviceFamily=[1],
             CFBundleSupportedPlatforms=["iPhoneOS"], UILaunchScreen={},
             UISupportedInterfaceOrientations=["UIInterfaceOrientationPortrait"])


def verify(binary):
    # Optional APIs must not prevent launch when the corresponding frameworks are absent.
    magic, arch, _, kind, commands = struct.unpack_from("<5I", binary)
    if (magic, arch, kind) != (0xfeedfacf, 0x0100000c, 2):
        raise ValueError("expected an arm64 Mach-O executable")
    required = {b"DeviceCheck", b"OSLog", b"CloudKit"}
    security = False
    target = False
    offset = 32
    for _ in range(commands):
        cmd, size = struct.unpack_from("<II", binary, offset)
        if cmd == 0x32:  # LC_BUILD_VERSION, iOS 16.5
            target = struct.unpack_from("<II", binary, offset + 8) == (2, 0x100500)
        if cmd == 0xC and b"/Security.framework/Security\0" in binary[offset:offset+size]:
            security = True
        if cmd == 0x80000018:  # LC_LOAD_WEAK_DYLIB
            path = binary[offset+24:offset+size].split(b"\0", 1)[0]
            required.discard(path.rsplit(b"/", 1)[-1])
        offset += size
    if not target or not security:
        raise ValueError("expected iOS 16.5 and Security.framework")
    if required:
        raise ValueError(f"missing weak framework references: {required}")


def build_comparator(tmp):
    # A separate Python zipapp for offline comparisons. Nothing is added to the IPA.
    tool = tmp / f"{APP}-compare-v{VERSION}.pyz"
    with ZipFile(tool, "w") as archive:
        for source, name in (("compare.py", "__main__.py"), ("cloud_events.py", "cloud_events.py")):
            info = ZipInfo(name)
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            archive.writestr(info, (HERE / source).read_bytes(), compress_type=ZIP_DEFLATED)
    dest = OUT / tool.name
    tool.replace(dest)
    print(f"Python 3.10+ | {dest}\nSHA256 {hashlib.sha256(dest.read_bytes()).hexdigest()}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk", type=Path, required=True, help="iPhoneOS16.5.sdk")
    parser.add_argument("--cc", type=Path, required=True, help="iOS clang executable")
    args = parser.parse_args()
    sdk, cc = args.sdk.resolve(), args.cc.absolute()
    OUT.mkdir(exist_ok=True)
    with TemporaryDirectory(dir=OUT) as tmp:
        binary = Path(tmp) / APP
        env = dict(os.environ, TMPDIR=tmp, PATH=str(cc.parent) + os.pathsep + os.environ["PATH"])
        subprocess.run([cc, "-target", "arm64-apple-ios16.5", "-isysroot", sdk,
                        "-fobjc-arc", "-fblocks", "-Os", "-Wall", "-Wextra", "-Werror",
                        *(HERE / name for name in SOURCES), "-lobjc", "-framework", "Foundation",
                        "-framework", "UIKit", "-weak_framework", "DeviceCheck",
                        "-weak_framework", "OSLog", "-weak_framework", "CloudKit",
                        "-framework", "Security",
                        "-o", binary], env=env, check=True)
        data = binary.read_bytes()
        verify(data)
        ipa = Path(tmp) / f"{APP}-v{VERSION}.ipa"
        with ZipFile(ipa, "w") as archive:
            for name, body, mode in [(APP, data, 0o100755),
                                     ("Info.plist", plistlib.dumps(PLIST), 0o100644)]:
                info = ZipInfo(f"Payload/{APP}.app/{name}")
                info.create_system = 3
                info.external_attr = mode << 16
                archive.writestr(info, body, compress_type=ZIP_DEFLATED)
        with ZipFile(ipa) as archive:
            if archive.testzip() is not None:
                raise ValueError("corrupt IPA")
        digest = hashlib.sha256(ipa.read_bytes()).hexdigest()
        dest = OUT / ipa.name
        ipa.replace(dest)
        print(f"arm64 iOS 16.5 | {dest}\nSHA256 {digest}")
        build_comparator(Path(tmp))


if __name__ == "__main__":
    main()
