# P1598 Userland 2C follow-up (trace contract 2)

This opt-in build adds observation only on iOS 16.5 (20F66). The same P1597
power policy, thermal/charge/GPU guards, boot arguments, #26 SYSTEM/Metal
runtime and USERDATA are retained. Direction 2A, MFC, PSCI and VFS are not
touched. Crash diagnostics and bundled SSH stay off.

- Source: `s9/p1598-poster-trace-2c-followup`; installer:
  `fix/s9-p1598-poster-trace-2c-followup-installer`.
- Fewer repeated freshness rows: synchronous datastore calls emit one counters
  summary. Log ceilings remain 128 per burst and 1024 per process, with reserve
  for control returns and finish entry/return. Coverage is still partial when
  rows are missing or capped; never infer absence from missing rows.
- Source IDs are local to a process/boot. A server→datastore scope is emitted
  only inside the original synchronous receiver. A request gets an enqueue ID
  only for the identical request object inside that synchronous wrapper.
  An exact-class, weak-lifetime builder return can link that request to a
  snapshot generation. Unknown/ambiguous/capacity cases have no claimed edge.
  A non-null builder return and the return of the enqueue wrapper do not
  prove a queue commit, cache reuse or rendering. No cross-process request ID
  is invented; XPC matching remains a candidate.
- Finish entry/return use the same per-call ID and stable snapshot generation
  across nesting. Return is not completion of downstream asynchronous work.

## Release and use

Before use, obtain **the successful matching BOOT-only** artifact from CI and
its Host Evidence. Check the image SHA-256 against `SHA256SUMS` and confirm
the receipt `P1598-POSTER-TRACE-2C-BOOT-ONLY.json` declares
`trace_contract: 2`, the follow-up profile, and the matching commits.
Only the `scion-starlte-p1598-poster-trace-2c-followup-boot-only.img` belongs
in **BOOT** on starlte. Do not flash SYSTEM/RECOVERY or wipe/format USERDATA.

Prefer a passive PuTTY log for the early boot and 340–390 s workloads, without
sending any commands. This is not a guarded collector PASS. Do not repeat boots
or attempt active collection when the device is hot. For a separate guarded
capture when appropriate, the new collector requires the new receipt, one
exact launchd boot banner and a valid nonce. It stops on the existing thermal
guards. The old kit/receipt is not accepted for live collection.

```powershell
powershell -NoProfile -File .\s9-p1598-2c-smoke.ps1 -Port COM125 -Seconds 650 -ReceiptPath .\P1598-POSTER-TRACE-2C-BOOT-ONLY.json -OutDir .\logs\p1598-followup-A
```

Release COM125 before changing capture programs; do not paste or merge another
boot banner into a log. An existing passive log can be decoded offline by
`node .\p1598-poster-trace-parse.mjs .\putty.log .\trace-review`
without connecting any device. Send the unmodified `serial.log` or
`putty.log`, new receipt, and `charger-protect.json` if the collector wrote it.
