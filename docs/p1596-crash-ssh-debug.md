# P1596 crash-report image: ReportCrash / osanalytics + optional key-only OpenSSH

This is an opt-in build-time feature in the **installer workflow branch**
fix/s9-p1596-diag-installer. It DOES NOT alter the kernel, P1596 diagnostic
policy, governor, thermal or charger guard, or host collector. It does NOT
enable the services on the currently installed phone or in recovery.

## Why opt-in instead of always enabled

The running v3-B image logs 8 PridePosterExtension SIGSEGVs, but the
20F66 userland job generator's default DENY list excludes ReportCrash
and osanalytics. It therefore cannot be assumed to have created .ips
reports. Allowing crash-report jobs can add CPU load and persistent
USERDATA writes on every crash and may exacerbate the thermal problem.
The two new workflow_dispatch switches both default to false:

- crash_diagnostics=true: export ALLOW="ReportCrash osanalytics" for
  userland/build.sh. mkjobs.py --rest creates on-demand launchd plists
  for services actually present in the stock IPSW and having
  MachServices. It removes RunAtLoad and KeepAlive, so these are not
  forced 24/7 daemons. Build fails if either generated service class is
  absent. **This only proves the jobs were packaged**, not that they
  successfully ran and wrote an .ips on the phone.
- ssh_debug=true: append openssh-server, openssh-client,
  openssh-sftp-server, libssl3, libmd0 to the pinned Procursus package
  preinstall. The underlying s-kernel userland/build.sh already stages
  ssh/authorized_keys and per-build host keys into /var/root/.ssh and
  includes the com.hakios.sshd.plist launchd job when a key is provided.
  Use key-only root login; no password authentication. The workflow
  generates a NEW Ed25519 host key per build, never checks it into git,
  and prints the PUBLIC host-key fingerprint in the build log and the
  encrypted artifact's host-evidence directory.
  These files alone cannot guarantee Wi-Fi service or sshd operation on
  the phone. The build fails if required package binaries, SSH job or
  persistent key staging are missing.
- false/false: previous package list and launchd job behavior unchanged.

## Creating your SSH client key (PC / Windows PowerShell)

Use an existing trusted Ed25519 public key, or create a NEW, device-specific
one on the PC:

    ssh-keygen -t ed25519 -f "$env:USERPROFILE\.ssh\s9_debug" -C "s9-debug"

Keep the private key (s9_debug) on the PC. Open
s9_debug.pub with a text editor and copy **only that one entire
ssh-ed25519 public-key line** into a GitHub Actions repository secret:

    S9_DEBUG_SSH_PUBKEY

Repository Settings > Secrets and variables > Actions > New repository
secret. The workflow must NOT receive the private key. It validates the
public key and creates a per-image host key on the Actions runner.

A separate repository secret INSTALLER_PASSPHRASE must already exist;
the resulting installer ZIP is uploaded ONLY inside an encrypted archive.
Never share the generated debug image publicly: a private SSH *host key*
is stored inside the encrypted firmware, and root SSH is network-exposed
when the phone's Wi-Fi is reachable. Use a trusted Wi-Fi network.

## Launching a diagnostic build, later (no flashing yet)

From GitHub Actions > s9-installer > Run workflow:

- Workflow branch: fix/s9-p1596-diag-installer
- kernel_ref: s9/p1596-diag (EXACT, not main)
- boot_args: keep the exact P1596 profile already accepted by its
  fail-fast preflight (no extra boot arguments or weakened guards)
- metal=true, fps=false, tweaks=true
- partition=SYSTEM, time_limit=0, userdata_blocks=starlte=13917184
- crash_diagnostics=true
- ssh_debug=true if an SSH public key secret has been provisioned;
  otherwise false (the phone may then need a separately installed SSH)

No kernel rebuild change is needed to enable ALLOW: stock mkjobs.py already
supports it, so the existing P1596 kernel SHA remains pinned.

The final build verifies the exact generated launchd jobs, Procursus
OpenSSH binaries, SSH key persistence and absence of sshd when not
selected. Host Evidence contains P1596-DEBUG-BUILD.txt, and with SSH
P1596-SSH-HOST-FINGERPRINT.txt. A GitHub Actions build has NOT been
triggered or tested as part of this change.

**STOP BEFORE FLASH:** The current s9-installer uses -U: it FORMATS
USERDATA and erases the previous persisted /private/var HFS+ volume,
including old crash reports/data. Do not flash until a verified off-phone
backup exists and the recovery/rollback plan is safe. The device is
currently cooling in recovery, so do not reboot repeatedly to induce
crashes or rush a diagnostic installation.

## Fetching reports after a future safe debug boot

First independently check thermal/charger status via existing read-only
console and monitor the device during a short diagnostic boot. ReportCrash
can be CPU intensive when PridePosterExtension crashes repeatedly.

When Wi-Fi is up and sshd is confirmed running, get the assigned IP
through the existing device console (for example: ifconfig en0). On the
Windows PC, verify the SSH host fingerprint matches the build's
P1596-SSH-HOST-FINGERPRINT.txt, then:

    ssh -o IdentitiesOnly=yes -i "$env:USERPROFILE\.ssh\s9_debug" root@DEVICE_IP

To check for crash reports read-only:

    ls -la /private/var/mobile/Library/Logs/CrashReporter/
    ls -la /private/var/logs/CrashReporter/

If SSH/SFTP works, from PowerShell:

    sftp -i "$env:USERPROFILE\.ssh\s9_debug" root@DEVICE_IP

Use sftp's ls/cd/get to copy only matching PridePosterExtension*.ips
or *.crash reports from a KNOWN same boot. Do not send private keys or
unrelated personal crash reports. If SFTP does not work, debug its
Procursus Subsystem configuration before assuming sshd is complete.

Place copied reports at:

    D:\sss9\logs\v3-hostv2-B\crash-reports\

For an actual future debug boot, use a NEW run folder instead of mixing
report origins. Feed the copied reports into the offline analysis:

    node .\_diag_hostv2\tools\p1596-pride-crash-lease.mjs .\logs\v3-hostv2-A .\logs\v3-hostv2-B .\logs\v3-hostv2-pride-crash-lease.json

The parser can read PC/FAR, crashed thread, frame and binary UUID from
a valid Apple .ips if present. It cannot infer root cause without
symbolication against the installed build. First verify the report
timestamp/boot provenance matches the capture.

## Regression / risk

    python .\_diag_inst\tools\test-p1596-crash-debug-config.py .\_diag_kernel

This tests the exact existing mkjobs.py DENY/ALLOW behavior in synthetic
files, removing RunAtLoad and KeepAlive for on-demand crash services,
plus the preexisting SSH key-only policy and installer build switches.
No network, SSH, device, sysctl, kernel edits, build or flash in this test.

A real end-to-end confirmation still needs a full CI installer build
with opted-in flags, and a guarded short on-device test AFTER backup,
cooldown and independent charger verification. If ReportCrash itself
induces thermal stress or constant crash/relaunch, stop and revert
to a build without crash_diagnostics.
