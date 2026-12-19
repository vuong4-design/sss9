# P1596 thermal control: BOOT only, reuse #26's SYSTEM and existing USERDATA

This is the **diagnostics OFF + bundled SSH OFF** case. It changes two switches,
not a crash-only controlled experiment. Both ReportCrash/osanalytics and the
bundled com.hakios.sshd job are omitted from the BOOT ramdisk's Redwood; no
settings, data, filesystem, network or launchd changes are performed on the
phone by this build. The reference is installer run #26 (50508572341), kernel
112a2d2bd0f7dedd759113c4610f9530580ed973, packaging source
54ae71c61be964582d2b97b5f3e5cee9fee481a9, Metal runtime
metal2vulkan-720ef1ce9ae2-c22927fe6fb4edb4, and the exact same starlte/c68 profile.

This comparison requires the existing **#26 SYSTEM** still on the phone and
the existing HFS+ USERDATA. This image replaces BOOT only; **do not use any
format-userdata ZIP, flash SYSTEM/RECOVERY, wipe Data or switch to a different
base**. Verify off-device BOOT/data backups and a route back to #26 before
any device test. The original `ufs_write=1 var_hfs=ufs_USERDATA_data
system_apfs=ufs_SYSTEM` boot arguments are kept. Running iOS can still write
to its existing USERDATA normally; keeping it is not a read-only mount.

The `/System/Library/LaunchDaemons` symlink of the installed #26 SYSTEM targets
`/redwood/LaunchDaemons`, supplied by the BOOT ramdisk. This changes which
system jobs are published without rebuilding SYSTEM on the phone. Conversely,
the pinned builder puts the large Metal runtime in SYSTEM at
`/usr/local/redwood/lib/libmetal2vulkan.dylib`; BOOT carries only its
`/lib/libmetal2vulkan.dylib` symlink. CI audits that exact symlink and the
runtime ID, Mach-O type and SHA-256 of the linked and packaged bytes in the
companion SYSTEM built during CI. That SYSTEM is not delivered, and this
check does not inspect your installed SYSTEM: keep the known #26 SYSTEM.
This profile does not
uninstall prior Sileo/Procursus packages, erase account files, rotate saved
keys, reset launchd overrides, or disable third-party sshd jobs from USERDATA.
If a separate sshd is already installed, verify it is not active; built-in SSH
OFF is **not** proof no process listens on port 22. There is no new SSH password,
daemon, or configuration added.

Take serial from boot and run the same read-only USB Host v2 collection. Check
that nonce is consistent within the report, the runtime is c22927fe6fb4edb4,
and there are no ReportCrash or osanalyticshelper launches/crash loops,
p1596-ssh-ready startup, sshd listener, or unexpected retained services.
Any such entry is a failed control, not a reason to delete files or alter
guards. Absence in a log missing startup rows does not prove services are OFF.
Use 150–295 s as the primary comparison (start temperatures, load and MIF
coverage); treat the 325–370 s thermal-stop window and the 475–600 s window
separately. Keep room temperature, initial temperatures, charger/input, display,
radios, cache history and collector fixed. Preserve all stop rules.

Encrypted output contains one standalone boot image, its checksum, this
guide, and provenance (not a recovery installer). Use only on starlte with the
known reference SYSTEM. No hardware verification is claimed by CI.
