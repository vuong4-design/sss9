# P1596-DIAG Host v2 (NO kernel rebuild)

This is a **host-only** change for the existing P1596-DIAG kernel
`62595c6c42abfb3cc141a8408eb4b58a6eacc48f`, pinned in
`tools/p1596-kernel.sha`. The XNU SHA and P1596 policy remain unchanged.
Do not flash or change boot arguments to use the parser with existing logs.

## Why v2 exists

The previous parser treated event **5=RESTORE_BEGIN** as if it were the wake
source event. Kernel records **8=WAKE**, **5=RESTORE_BEGIN**,
**6=RESTORE_DONE**, **7=RESTORE_FAILED**; in event 8:
`src` is the coalesced source mask and `aux` is the first source bit.
The first bit is not proof of which process initiated a minute-aligned update.

Host v2 joins monotonic 26 MHz timestamps from the read-only ring and serial:
`p1542-gpu-job queued/wake_begin/wake_end/job_end`,
`p1585-xpc-clock`, `p12710-surface`, `p1279-gl`,
`p1279-upload`, `cputop` and the existing TMU samples.
Clock anchors are checked for consistency; minute-alignment is a hypothesis
about UI behavior, **not proof of the exact timer/process owner**.

The original four reports still exist:
`clockEvidence`, `wakeAndReentry`, `residencyAndThermal`,
`traceQuality`. New output:
`gpuJobs`, `uiGroups`, `serialEvidence`,
`timerEvidence`, `guardEvidence`. Missing records or missing
serial produce `UNKNOWN` / null, never invented timestamps.

The UI groups are distinguished by observed bytes:
- small minute update: 6,912 bytes and aligned within the first 250 ms of a UTC minute;
- late large UI: >=1 MiB uploaded in at least 3 uploads, separately classified;
- other: UNKNOWN.

`p1279-gl` reports sampled GL/client wall time, **not GPU scanout time**.
`p12710-surface` matches by serial-log proximity and GL context and
does not prove which process or timer requested the frame.
Ticket 1 of `232534` has an aggregated 7-frame GL window; it cannot be
claimed as a 1:1 frame proof.

## Offline forensic analysis of the two existing captures

No device access or kernel build required. From workspace `D:\sss9`, use the new Host v2 worktree:

```powershell
node .\_diag_hostv2\tools\p1596-diag-parse.mjs .\logs\rev1596-20261216-232534\charger-protect.json
node .\_diag_hostv2\tools\p1596-diag-parse.mjs .\logs\rev1596-20261216-234740\charger-protect.json
```

Place `serial.log` beside `charger-protect.json`.
Host v2 accepts PowerShell UTF-8 BOM.
Expected combined regression: 5 complete Mali paths (2+3), 1 UFS wake
at ~112.17s, 8 small UTC-minute tickets (4+4), and two larger ticket 5
events. Both captures stopped at thermal guard; no assertion of late
GPU/Bus restore success after trace stopped around 289s.

For tests, run from `D:\sss9\_diag_hostv2`:
```powershell
node .\tools\test-p1596-diag.mjs
node .\tools\test-p1596-hostv2.mjs
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\test-p1596-hostv2-collector.ps1
```

## Host v2-A/B regression (same binary, offline)

From the workspace root, use a **new output path** to preserve the original B report:

```powershell
node .\_diag_hostv2\tools\p1596-diag-parse.mjs .\logs\hostv2-A\charger-protect.json .\A-replay.json
node .\_diag_hostv2\tools\p1596-diag-parse.mjs .\logs\hostv2-B\charger-protect.json .\B-replay.json
```

The normal GPU safety read is mandatory: an exact matched
`p1539_gpu_stats: error (16)` is `GPU_SNAPSHOT_BUSY`, with unknown fault
and wake_failed. Stop incomplete, no retry or old snapshot; other errors
and all thermal, charger and GPU guards still stop as before.

`mandatoryMif` is the comparable measurement. Both runs use the regular
counter reads, never extra requests or optional burst reads. The collector
records send/receive times on a monotonic host clock for mandatory MIF
and existing TMU reads. For legacy serial, recognize the startup/watch
read by its preceding OIDs. Bound each counter's device time with the
valid TMU reads on either side (sample/26 MHz + age_ms, allowing ms
quantization). Use monotonicity and at most 1 ms of counter growth per
elapsed ms to bound both window endpoints, without assuming linear load.
A missing outer endpoint, reset, or inconsistent bounds yields null, not
an extrapolated acceptance number. Interior spans are distinct from
whole-window bounds. `burstOnly` retains the old measurement and its edges.

At 150–295 s, mandatory bounds in these fixtures are A **74.86–77.73%**
and B **74.10–75.72%**; both cross 75%. B's burst span is 164.95–285.97 s:
73.62% over 121.02/145 s only. This is governor accounting, not physical
DRAM rate. A stopped on RAPID_RISE at 344.979 s; B stopped incomplete on
the missing GPU snapshot at 389.990 s. Neither the extra elapsed time nor
these unmatched starts (thermal, charging lease, PosterBoard) establish
a cooling benefit.

`traceQuality` compares sequences with inclusive retained ranges and
the post-read head of each burst, not line counts. B retained 48–160:
113 contiguous events, but 1–47 missing; 1–12 clock samples, and two
bursts whose head changed. No final head was sampled at stop. Three
Mali restores remain matched; the late wake source and timer owner do not.

## Next A/B on **same** kernel and boot arguments

Run A and B from `D:\sss9\_diag_hostv2`. A: baseline existing host reads (no optional DIAG ring bursts):
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\s9-rev1596-auto.ps1 -Port COM125 -Seconds 650
```
B: identical script and host safety guards with DIAG capture enabled:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\s9-rev1596-auto.ps1 -Port COM125 -Seconds 650 -DiagTrace
```
This contrast isolates the marginal **DIAG burst** overhead, not the
total overhead of the base host collector. Both include the base collector's
read-only safety and evidence checks. Make separate fresh boots, match
ambient temperature, initial battery/TMU temperatures, charging state,
brightness, Wi-Fi/radio, app state, screen and input. Use the same
kernel/installer SHA from P1596-DIAG. Never disable guards or add
boot arguments. A stopped capture is not a PASS; do not rerun on a
same-boot latched charger fault.

The new B collector reads only the new portion of the 512-entry static ring,
caps trace at 12 pages and clock at 8 pages per burst, and **skips clock pages
when clock_next does not advance**. It records truncation/overrun and
before/after heads so the parser can detect races and missing sequences.
Read-only `p6_usb_ticks`, `p6_usb_connected_ticks`,
`p6_usb_overlap_ticks`, and `p125_status` are sampled at most once
per 60s when DIAG capture is active. **No p125 lease is armed**.
No new optional trace burst occurs in the protected boot interval 300-470s
or after thermal STOP. These limitations mean ticket 5 may have
no Bus episode in host trace; host v2 uses retained serial instead and
marks Bus/restore fields UNKNOWN.

## Timer-ownership handoff

The independent P1598/P1599 fork claims approx. 4,750 timer IRQ/s on BIG,
including 8,773 `_thread_timer_expire` callbacks per 2s.
Our P1596-DIAG binary does **not** expose the target PID/TID of timed waits.
The timerEvidence report can measure the P6 USB gadget poll rate and read
P125 status but **must show threadOwner=UNKNOWN**. Do not extrapolate USB
thread-call ticks into total GIC timer IRQs, or infer P1599 driver changes
are safe on this kernel. If measurements show high idle wakeups, the next
kernel build should introduce only a bounded, per-thread timed-wait owner
probe (separate implementation, no generic timer coalescing).

No P1597, P1599, GPU grace 13s, MIF OPP, UFS, PSCI, charger or thermal
policy changes belong to Host v2.
