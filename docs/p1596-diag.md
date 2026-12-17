# P1596-DIAG (source P1596 fixed policy; no OPP change)

## Provenance and safety

Kernel base: `fd3b4a8a52eb4cfd1f778a28ef1d8054d308f1d6`.
Installer base: `5fa10b9f455f386fc8df845d6e896e1cbf3b69a5`.
XNU pin: `cb31ff14801b1807b0f5f33ca2b08628ecbe022e` from `tools/p1271462-xnu.sha`.
Kernel branch `s9/p1596-diag`, installer `fix/s9-p1596-diag-installer`.
The installer lock `tools/p1596-kernel.sha` must equal the **new** diagnostic kernel SHA.
No CPU_OFF / CPU_SUSPEND, voltage/OPP, ECT MINLOCK, UFS threshold, 2 quiet windows, charger, thermal, boot-arg changes are authorized.

## Kernel evidence

`kern.hakios.p1596_trace_info` returns capacity, next sequence, overwritten, invalid-attribution count, IRQ-deferred count and restore-failure count.

`p1596_trace_page0 .. p1596_trace_page170`: 3 reverse-order records per page (512-record static ring). Each record:
`seq:ticks:episode:event:stage:source_hex:blocker_hex:from_khz:to_khz:rc:aux:dt_ticks`.
Pages are snapshots relative to the current ring head, **not stable sequence-anchored**; host must deduplicate by sequence and flag gaps. Tick rate 26 MHz.
No ring reset or memory allocation during a read.

`p1596_clock_page0 .. p1596_clock_page15`: 2 raw CMU records per page:
`seq:ticks:episode:phase:quality_hex:pll_a:pll_b:mux_a:mux_b:pll_khz:ddrphy2x_khz`.
Clock phase PRE=1, LOW=2, POST=3. A PLL-decode success is **not** direct DDR clock measurement. Alternative mux parent without decoded topology remains unverified. Clock quality flags:
MAP_FAIL=1, MIF_UNSTABLE=2, PLL_INVALID=4, MUX_BUSY=8, ALT_PARENT=16,
PLL_DECODED=32, TOP_UNSTABLE=64. MIF pair stability is distinguished from changing unrelated TOP registers.
A LOW snapshot absent due to early wake is NO_SETTLED, never a fabricated 676 MHz sample.

`p1596_trace_block0,1`: overlapping blocker residence times in 26 MHz ticks.
BLOCK mask: START=1, ACPM=2, FINGERS=4, ACTIVE=8, PSR=16, GPU=32, MFC=64,
UFS=128, QUIET_WINDOW=256, WAKE=512, FAULT=1024.
For blocking attribution, union over overlapping bits is **not** a sum of independent durations.

Wake source mask:
UNKNOWN=1, TOUCH=2, FINGERS=4, FRAME=8, DECON=16, MALI=32,
MFC_OPEN=64, MFC_IOCTL=128, UFS=256.
Two sources in one wake episode are a **set**, not chronological first-source proof.

Bus event:
ENTER_BEGIN=1, STEP=2, ENTER_OK=3, ENTER_ABORT=4,
RESTORE_BEGIN=5, RESTORE_DONE=6, RESTORE_FAILED=7,
WAKE=8, BLOCK=9, CLOCK=10, NO_SETTLED=11, FVP=12.
Stage codes are in `hakios.p1596_diag.h`. A restore ACK is **not**
a physical clock readback; a missing segment remains UNKNOWN.

## Single paired workflow

Actions > `s9-installer` from **fix/s9-p1596-diag-installer** with
`kernel_ref=s9/p1596-diag`. Use the exact tested `boot_args` (no extra flags):

```text
hi=2 panel=1 p122=1 p12_gpu_boot_auto=1 mali_gov=1 mali_gov_frame=450 mali_probe=1 p3power=1 max77705_fg_s=10 p1273=1 p1274=1 p1275=1 p12751=1 p12752=1 p12753=1 p12754=1 p127545_qch=1 p127545_disp=1 p127545_ect=1 p1277=1 p1278=2 p1279=1 c68=1
```

Set `partition=SYSTEM`, `metal=true`, `fps=false`, `tweaks=true`,
`time_limit=0`, `userdata_blocks=starlte=13917184`, `packaging_ref=main`.
The workflow adds `shub=6 bt=7 fps_log=1 metal=2 camtl=0` to the
242-byte input to form the exact 280/280-byte per-device boot payload.
`p1278=2` and `c68=1` are required for P1596 admission; do not add
`p1596=1`, `p1596_diag=1`, charging overrides or thermal overrides.
The workflow verifies the exact kernel SHA lock and the linked BOOT kernel's
read-only P1596-DIAG sysctl names. This is a build-time check, not a runtime
sysctl-registration or BOOT partition readback guarantee. Source manifest
includes kernel / installer / pinned XNU SHAs.
The diagnostics parser and instructions are attached to host-evidence artifact.
Do not flash before the CI build passes and the checksums are verified.

## Device session A (natural boot, no touch)

Capture serial from early boot. Match ambient temperature, battery initial
temperature, screen brightness, charging, apps and radios to baseline P1596.
Run from workspace root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\s9-rev1596-auto.ps1 -Port COM125 -DiagTrace -Seconds 650
```

The extended `-Seconds` is **host capture time**, not permission to bypass
thermal / charger / ACPI / USB guard. The host script retains the original
stop logic, read-only USB requests and never changes registers.
Windows: 64-150, 150-295, 295-475, 475-600 seconds boot age.
The 475-600s window is idle only if actual process load shows it.

After capture:

```powershell
node .\tools\p1596-diag-parse.mjs .\logs\rev1596-YYYYMMDD-HHMMSS\charger-protect.json
```

Output is `p1596-diag-analysis.json` with 4 tables:
clock evidence, wake/reentry, residency/thermal and trace quality.

## Device session B (trigger matrix)

Same kernel + installer commit as A. Only after the device is stable, wait
for `mif_scaled=1` then separately run a touch, a DECON frame, a Mali wake,
a MFC-open/close and a read-only UFS request. Wait for low state or
record blocker before proceeding. Preserve host timestamps and exact UFS
request size from driver: a file read may hit pagecache or be split.
Never provoke multiple wake sources simultaneously intentionally.

Stop on the existing thermal guard, any NEW ACPM/restore, UFS, display
or charger rollback fault; do not claim pass on missing data.
For clock uncertainty retain 676 MHz pilot and diagnose topology offline,
**do not lower MIF further**.
