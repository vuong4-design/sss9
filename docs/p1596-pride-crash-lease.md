# P1596 PridePoster crash report attribution (offline)

## Optional Pride bridge resource witness

The instrumented userland emits these rows only in `PridePosterExtension`
under the existing opt-in `c68=1` P1596-DIAG profile. Keep the exact locked
boot-argument string; no extra token is required. Outside that profile it
is off. The new rows are best-effort console only, with no file or NSLog
fallback under contention, and make no policy change. No forced crash or additional host
polls are needed; keep the original serial capture and any naturally created
same-boot reports. This change does not start or install a device image.

JSON adds `A/B.pride.resourceTrace`; Markdown summarizes coverage. The wire
format is fixed numeric metadata with process-local IDs, not addresses or
kernel tickets. `up_us` is `CLOCK_UPTIME_RAW` microseconds. Do not join it to
wall time or 26 MHz trace ticks without an independently verified mapping.
The host requires adjacent evidence for the serial boot nonce and a unique
witnessed PID lifecycle before using explicit command/texture pairs. Missing
spawn, duplicated or discontinuous per-thread sequence, main record loss, and
budget rows are not proof of absence. No seen budget row does not prove the
tail was captured.

Per-process buckets cap command, texture, bind, dictionary, progress,
release and refusal rows (44 observations plus at most 7 loss markers).
`texture_bind.kind=1/2/3` is compute/vertex/fragment backend bind result;
4/5 are frontend color/depth/stencil attachment and resolve-owner capture
(not GPU submission). `owners_release.why=1` is a local refusal. Native
callbacks can be seen before `submit_return`. A logged dictionary return,
texture bind or completion does not by itself prove Pride rendered an image
or identify the operand inside MPS. With old captures the trace correctly
reports `NOT_CAPTURED`.



This is an OFFLINE, READ-ONLY analysis of an already captured A/B run.
It does NOT modify Metal/MPSImage, kernel/GPU grace, USB polling, MIF, PSCI,
charger policy, the thermal guard or the existing Host v2 collector. It
does not open COM/SSH, issue sysctl commands, flash or build.

## Run from D:\sss9 (PowerShell)

    Set-Location D:\sss9
    node .\_diag_hostv2\tools\p1596-pride-crash-lease.mjs .\logs\v4-hostv2-A .\logs\v4-hostv2-B .\logs\v4-hostv2-pride-verified.json

For a later independently collected pair, substitute its two capture folders
and use a fresh output name. The command writes JSON and adjacent Markdown;
it does not write to either input folder. Copy only the relevant original
crash reports from each boot into that capture's `crash\` folder. The tool
also recognizes `crash-reports\`, hidden and nested reports. An optional
fourth directory is considered for both arms, but a candidate is never
matched merely because it was placed under one arm.

Keep each pair's unmodified `serial.log`, `charger-protect.json` and
`P1590-JOB-AUDIT.txt` with its reports; preserve report filenames and bytes.
When requesting a review, include those inputs, the report(s), and the result
JSON/Markdown if convenient. Do not share passwords, private SSH keys or
unrelated crash reports. A missing report or partial serial is a valid result;
do not reboot just to collect another record.

Examples of output: `MATCHED_FAULT_CONTEXT` on v4-A, `NO_IPS_OR_CRASH_FILES`
for Pride on v4-B, and `CANDIDATE_REPORTS_ONLY` if reports are present but
their provenance cannot be established. The tool matches the exact executable,
one captured PID/spawn/SIGSEGV, source OS build, per-process shared-cache
metadata and the serial-backed boot nonce. Fault-context PASS additionally
requires a numeric PC mapped to the crashed first frame, its image UUID,
and numeric FAR. Same-size files, PID reuse, copy time or report filename are
not a match. When witnessed at 26 MHz, `.ips` process-exit ticks are shown
separately from serial clock extrapolation; they are not an exact fault tick.
An optional extra directory does not override any of these checks. A CLI
exit code of zero means offline processing succeeded, not matched-boot PASS
or proof of root cause. A/B eligibility does not establish matched workloads.

Regression test:

    cd D:\sss9\_diag_hostv2
    node .\tools\test-p1596-pride-crash-lease.mjs

It covers realistic structured reports, hidden/nested discovery, duplicate
copies, old same-PID reports, wrong executable/PID/OS/cache/uptime, malformed
or unmapped PC, conflicting report registers, and real v3/v4 when available.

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

## v4 fault evidence and next step

- v4-A's report `PridePosterExtension-2026-12-19-000408.ips` matches PID 151.
  Its boot-relative process-exit tick at 26 MHz is 355.105974 s; the wall clock
  stepped earlier in this boot. It records FAR 0x18 and MPSCore + 0x41b9c
  (`MPSAutoCache`), image UUID `93900a3d-5f3f-34ba-8478-8b721c2b8ae3`.
- v4-A's hidden report for PID 385 stays an unmatched historical candidate.
  v4-B shows serial Pride SIGSEGVs without a matching Pride report.
- A matched crash site does not identify the bad object or prove that
  `NBCommandBuffer -userDictionary` caused it. Continue compatibility
  investigation only with the matching iOS 20F66 cache/images. Do not
  disable protections or adjust GPU/USB/MIF policy using a crash report.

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
