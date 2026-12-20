# P1598 Userland 2C Poster Trace: BOOT only, reuse #26 SYSTEM and existing USERDATA

This build pairs `s9/p1598-poster-trace-2c` (branched directly from P1597 `3b5bf64`) with the
exact **diagnostics OFF + bundled SSH OFF** standalone BOOT-only profile, reusing the
already installed **#26 SYSTEM** (`metal2vulkan-720ef1ce9ae2-c22927fe6fb4edb4`) and
existing warm `USERDATA`.

## Scope (strictly narrowed Userland 2C only)
1. **Triggering activity (`SpringBoard` -> `PRSService` -> `PosterBoard PRSServer`)**:
   - ObjC swizzling only (zero `__TEXT` patching), fail-closed against iOS 16.5 (`20F66`)
     Mach-O `LC_UUID`s and exact ObjC method type encodings.
   - Slide-normalized return address classification on `SBPosterBoardUpdateManager`
     (`XPC_ACTIVITY_CHECK_IN` vs `XPC_ACTIVITY_RUN` vs `APP_CHANGE` vs `UNKNOWN_CALLSITE`).
   - Async token propagation across `performAfterFirstUnlockSinceBootUsingBlock:` and
     XPC completion blocks via ARC block wrappers (never relying on TLS across async queues).
   - `BSServiceConnection currentContext` `remoteProcess` observation on `PRSServer`, with
     strictly conservative offline pairing (`CANDIDATE_MATCH` with `proven_same_request: false`,
     `AMBIGUOUS_OVERLAP`, `UNKNOWN_SENDER`).
2. **Cache decision & 5-milestone `PBFPosterSnapshotter` lifecycle (`PosterBoard`)**:
   - Zero extra file/image reads; observes only original calls and getters.
   - Strict separation of cache buckets (`CACHE_DISABLED_BY_REQUEST`,
     `EXISTS_YES_NOT_PROVEN_USED` vs `EXISTS_YES_REUSED`, `REACHABILITY_FALSE` vs
     `UNKNOWN_NO_FETCH`, `IMAGE_FETCH_FAILED`, `RESERVATION_ERR`).
   - Strict 5-milestone Snapshotter tracking (`BOOTUP_DECISION`, `EXTENSION_LAUNCH_REQUESTED`,
     `SCENE_OBSERVED`, `RENDER_CALLBACK_RETURNED`, `CACHE_WRITE_RESULT`, `SNAP_FINISHED`).
3. **Unchanged / Excluded**:
   - Zero kernel changes (kernel IPC ring expansion deferred; VFS untouched; P1597 Mali idle-gating,
     thermal, MIF, charger, and guards unchanged).
   - Zero Direction 2A (`mfc_decoder.c`) changes; `backboardd` (`libhakios.dylib`) unchanged.
   - Zero `boot-args` changes (exact locked 280-byte `c68=1` profile).
   - CI audits `/redwood/lib/libhakios.profiler.dylib` inside BOOT `root.apfs` directly
     (`regular` file, ARM64 `MH_DYLIB`, `p1598-cache:` witness, exact SHA-256) and writes
     `boot_epoch` + `profiler_dylib_sha256` into `P1598-POSTER-TRACE-2C-BOOT-ONLY.json`.

## Flash & Collection Checklist
- Flash `scion-starlte-p1598-poster-trace-2c-boot-only.img` to **BOOT only** in TWRP.
  Do **not** flash SYSTEM/RECOVERY or wipe/format USERDATA.
- Run the receipt-driven host collector:
  ```powershell
  .\s9-p1598-2c-smoke.ps1 -ReceiptPath .\P1598-POSTER-TRACE-2C-BOOT-ONLY.json -Port COM125
  ```
- Inspect `p1598-poster-trace.json` and `p1598-raw.txt` alongside `serial.log` and `report.json`.
