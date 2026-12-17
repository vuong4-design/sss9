# P1596 offline Poster/GPU/MIF + USB forensics

Scope: existing P1596-DIAG BOOT kernel 62595c6c42abfb3cc141a8408eb4b58a6eacc48f,
existing captures only, and the Host v2 offline parser. **No device commands, writes,
new sampling, changes to boot arguments, charger, thermal, PSCI, MIF OPP or USB cadence.**

## Run

From D:\sss9, first decode the two captures with the CURRENT Host v2 parser:

    node .\_diag_hostv2\tools\p1596-diag-parse.mjs .\logs\newhostv2-A\charger-protect.json .\logs\newhostv2-A\p1596-hostv2-analysis.json
    node .\_diag_hostv2\tools\p1596-diag-parse.mjs .\logs\newhostv2-B\charger-protect.json .\logs\newhostv2-B\p1596-hostv2-analysis.json

Then create a structured forensic result and human-readable summary:

    node .\_diag_hostv2\tools\p1596-poster-usb-forensics.mjs .\logs\newhostv2-A .\logs\newhostv2-B .\logs\newhostv2-poster-usb-forensics.json

The second command also writes newhostv2-poster-usb-forensics.md beside the JSON.
It never opens COM ports. It **requires** per-run charger-protect.json and serial.log
and will refuse a decoded-analysis SHA inconsistent with the recorded audit.
When the parser report is absent, the result shows unknown MIF/USB coverage;
do not treat that as a successful acceptance test.

Regression test from _diag_hostv2:

    node .\tools\test-p1596-poster-usb-forensics.mjs

## Clock, coverage and origin

- GPU ticket queuedBootSeconds is taken from queuedTicks / 26,000,000.
  The ticket #5 is **not** proof that PosterBoard issued a GPU wake.
- TMU samples use the actual TMU sample tick / 26 MHz, deduplicated. Average
  and maximum are over available samples, not thermal equilibrium.
- cputop "N s" is a coarse integral uptime field, grouped to one peak
  row per second to avoid weighting repeated lines more heavily. It measures
  sampled process user+sys %, not total IRQ, per-core CPU-ms or WFI. CPU-ms
  is deliberately null.
- The GPU job list and mandatory-MIF interval bounds come from the existing
  P1596 Host v2 decoder. Missing trace sequences and unmatched episodes
  stay UNKNOWN. MIF residency is governor accounting: the LOW alternate clock
  parent is not independently decoded as actual DRAM frequency.
- p12713-ufs-io has sampling scope 1-in-128. Its PID/operation is not a complete
  PRB filesystem attribution. Missing PRB lines, names or extents do not prove
  no filesystem work; the report does not invent a producer identity.

## USB: what exists and what is not measured

Inspected current kernel source:
drivers/usb/hakios.dwc3.c (lines 330-332, 439-454, 2274-2343).

The normal connected USB gadget thread_call is scheduled every 2 ms (not
a GIC interrupt count). When disconnected it uses 20 ms. Its optional
screen-off quiet relaxation defaults to 0 ms until p9_usb_off_ms is set;
the separate P127_USB mode can choose 8 ms. Even then, connected,
not link_stopped, shot.phase == SHOT_OFF, ring_head == ring_tail and display
requested OFF must all hold. Pending log, transfer, console, endpoint and
recovery paths cannot be arbitrarily slowed.

The B capture measures approximately 481-491 USB connected callback/s,
but neither A nor B exposes per-poll reasons that prevented relaxation.
The report retains P125 state snapshots if present, but these are NOT a
substitute for ring/endpoint/EP0 admission evidence or a timer owner.
No p9-usb log only means not observed in the serial, not proof it was never set.
Do not infer GIC IRQ, watts, cause of wake or a safe 8 ms setting from P6.

## Completed newhostv2 A/B observations

- Both completed 650-second collector runs with no host writes.
- Ticket #5 queued at about 341.938 s (A) and 342.001 s (B);
  its large UI upload is observed but the process/timer producer remains unknown.
- Poster-family sampled peak during 295-475 s: about 397% (A) / 306% (B).
  Other concurrent work may be significant.
- Governor low-MIF residency over boot 475-600 s is bounded at
  A 68.83-70.45%, B 68.86-69.33%, below 75%. This does not measure DRAM
  clock, watts or idle-cluster power.
- B collected 329 P1596 trace events but 103 interior sequence gaps;
  absent episode details stay UNKNOWN. It is not a complete trace of #5.
- The capture starts differ: BIG 65°C A versus 59°C B; battery 35°C A
  versus 33°C B. Do not infer A/B causal thermal benefit.

## Evidence gates before any new kernel build

1. Complete an offline timeline for 150-295, 295-475, 475-600 s and later
   while retaining missing data. Do not align cputop samples as if they had
   exact device tick timestamps.
2. For #5, isolate PRB/Foundation cold-open and first GPU producer, with a
   bounded kernel/host trace only if existing records cannot do so. Do not
   increase optional reads in the protected boot interval 300-470 s.
3. For USB, if reducing idle wakeups remains a goal, first attribute
   per-condition admission denials (link/EP0/IN/OUT/log/shot/display/P127,
   command/recovery), with read-only, bounded telemetry. No generic poll
   backoff and no change to console responsiveness on speculation.
4. Validate on matched ambient/battery/brightness/radio/workload and compare
   power only with calibrated whole-device or rail measurements. No extra
   PSCI, MIF or charger experiment belongs to this host-only change.
