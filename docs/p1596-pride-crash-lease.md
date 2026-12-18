# P1596 v3 PridePoster crash / GL / GPU and stopped-A charger lease

This is an OFFLINE, READ-ONLY analysis of an already captured A/B run.
It does NOT modify Metal/MPSImage, kernel/GPU grace, USB polling, MIF, PSCI,
charger policy, the thermal guard or the existing Host v2 collector. It
does not open COM/SSH, issue sysctl commands, flash or build.

## Run from D:\sss9

    node .\_diag_hostv2\tools\p1596-pride-crash-lease.mjs .\logs\v3-hostv2-A .\logs\v3-hostv2-B .\logs\v3-hostv2-pride-crash-lease.json

This creates a JSON result and an adjacent Markdown report. It is normal
for the command to exit 0 while the report records paired=false: the
A capture STOPPED_THERMAL and must never pass a matched-run acceptance gate.

Regression test:

    cd D:\sss9\_diag_hostv2
    node .\tools\test-p1596-pride-crash-lease.mjs

The test uses synthetic fixtures, tests that a mismatch of command-buffer
pointers cannot match a Pride crash, tests optional crash-report parsing,
and verifies real v3 evidence when the files exist.

## v3 facts, evidence quality

- v3-A STOPPED_THERMAL / RAPID_RISE at boot ~343.972 s. Final charger
  snapshot: active=1, input_ma=900, rollback_verified=0, fault=0.
  **NOT VERIFIED AFTER STOP**. This is not proof rollback eventually
  failed; nor does it measure the current live lease after a reboot.
- v3-B completed 650 s, charger active=0/input_ma=475/rollback_verified=1,
  MIF and GPU fault zero. It is a separate boot: B's rollback does not
  prove that A's charger lease rolled back.
- Same audited P1596 kernel 62595c6c42abfb3cc141a8408eb4b58a6eacc48f
  and installer ef66da158a3427e8413a817c2416842273de7369. Separate
  boot nonces; paired thermal/power comparison is rejected because A stopped.
- v3-B has 371/371 trace events, 12/12 clock records to final header.
  #5 was a MALI wake at ~343.262 s and a sampled 10,921,472-byte GL group
  at ~343.387 s. Backboardd PID 18 owns the logged GL context. The GPU
  submitter PID/TID and the initiating Poster work remain UNKNOWN.
- v3-B GPU-off blocker lasts 51.110857 s from 344.174008 to 395.284865.
  Last sampled large upload group at 379.445987 s, GPU OFF at
  394.465691 s, ~15.020 s later. This is not proof the last *actual*
  GPU submission happened at 379.446 s.

PridePosterExtension crashed eight times, each with its own PID, from
approximately boot 348.919 through 382.080 s. Every crash PID has a
bounded (<80 serial lines) trace with (1) MPSCore/MPSImage/PridePoster
frames, (2) the second getter of its NBCommandBuffer userDictionary
(read=2, entries=1, committed=0), and (3) userdict-return with the
**same command-buffer pointer** following that getter. It is strong
correlation, NOT the faulting PC or root cause. The crash-restart loop
starts several seconds after #5; it cannot explain the initial wake by
itself.

These wall-clock crash times are translated to boot uptime by
extrapolating **7 early p1585-xpc-clock anchor rows (~17-47 s)**, not
direct device ticks. The UTC parser has only millisecond precision;
do not use microsecond fractions in the report as real accuracy.
GL groups and MIF trace use device ticks and are independent.

CPU cputop extension rows show sampled percentages. The tool reports
a nominal one-second equivalent and a separate incomplete
consecutive-sample integration, but both are approximate and
**cpuTimeActualSec=null**. No precise 17.79 CPU-second claim.

## How to close the Metal/MPS crash attribution gap

No matching PridePosterExtension .ips or .crash crash report was found
in the supplied log directories. The on-device crash PC, FAR,
crashed-thread stack and image UUIDs are REQUIRED to locate the fault.
The native implementation is in
_diag_kernel/userland/src/metalvk/NativeBridgeMetalFrontend.mm,
NBCommandBuffer -userDictionary around lines 1890-1937; the returned
NSMutableDictionary and class-name logs alone are not a crash fix.

When you independently obtain matching *same-boot* crash reports from
the device CrashReporter using a supported read-only file transfer,
copy them to:

    D:\sss9\logs\v3-hostv2-B\crash-reports\PridePosterExtension-*.ips

Then rerun the command above. Optionally pass a fourth argument
pointing to a directory already containing copied .ips/.crash files.
The parser will hash each file and try to extract EXC type, crashed
thread, PC, FAR, first frame and image UUID, but does NOT claim root
cause until the stack is symbolicated and compared to the actual
installed binary. Do not assume crash logs from a different boot match.

## Charger safety gate before any future run

v3-A's last captured charger lease was **900mA ACTIVE and rollback
unverified** at stop. No live device read was performed in this analysis,
and a historical file cannot verify the current hardware state.

Before a further powered A/B experiment, independently inspect the
current boot through your existing *read-only* serial console.
The sysctl query to review, **not automatically executed by this tool**:

    sysctl kern.hakios.p1591_charger_stats

Check input_ma, active, rollback_verified, fault and guard in the reply.
If a lease is still active, there is a fault, readings are stale/missing,
or the current state cannot be independently established, **do not
start another test**. Use the device's established safe recovery
procedure; do not force a rollback or lower thermal thresholds merely
to make this forensic report pass. A new boot's 475mA observation
cannot retroactively prove rollback after v3-A's stop.

No USB/display/host capture commands should be inserted inside the
protected boot interval 300-470 s for this investigation. No further
kernel build or full installer flash is justified by the available data.
