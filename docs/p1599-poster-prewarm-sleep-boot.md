# P1599 Option A: Defer PosterBoard Boot Prewarm to Screen Sleep (BOOT only)

This build pairs `s9/p1599-poster-prewarm-sleep` (branched directly from stable CI #30 `837004c`)
with the exact **diagnostics OFF + bundled SSH OFF** standalone BOOT-only profile, reusing the
already installed **#26 SYSTEM** (`metal2vulkan-720ef1ce9ae2-c22927fe6fb4edb4`) and existing
warm `USERDATA`.

## Scope (Option A only)
1. **SpringBoard `libhakios.sb.dylib` (`userland/src/inject_sb.c`)**:
   - Hooks `-[SBPosterBoardUpdateManager _criteriaForUpdate:]` (iOS 16.5 `20F66` unslid
     `0x1c4e2bd2c`, exact type encoding `@24@0:8q16`, fail-closed).
   - For `update == 0` (`com.apple.springboard.posterboardupdate.prewarm`) only, when the returned
     object is an XPC dictionary (`xpc_get_type(criteria) == &_xpc_type_dictionary`), sets
     `XPC_ACTIVITY_REQUIRE_SCREEN_SLEEP` (`"RequireScreenSleep"`) to `true` and logs
     `hakios: p1599-poster-prewarm: update=0 RequireScreenSleep 0->1 ...`.
   - Leaves `overnight` (`update == 1`), `APP_CHANGE`, wallpaper rendering, `PosterBoard`, and
     `AllowBattery` untouched.
2. **Unchanged / Preserved**:
   - `libhakios.profiler.dylib` (`P1598_TRACE=1`) is byte-for-byte identical to stable CI #30
     (zero `objc_storeWeakOrNil`, zero PosterBoard changes) so `executeUpdate:` / `prewarm`
     non-firing remains directly observable in serial logs.
   - Zero kernel changes, zero `boot-args` changes (exact locked 280-byte `c68=1` profile).
   - CI audits both `/redwood/lib/libhakios.profiler.dylib` (`p1598-cache:`) and
     `/redwood/lib/libhakios.sb.dylib` (`p1599-poster-prewarm:`) as regular ARM64 Mach-O dylibs
     inside BOOT `root.apfs` and writes their exact SHA-256 digests into
     `P1599-POSTER-PREWARM-SLEEP-BOOT-ONLY.json`.

## Flash & Passive Verification Checklist (`0 -> 400 s`, screen awake)
- Flash `scion-starlte-p1599-poster-prewarm-sleep-boot-only.img` to **BOOT only** in TWRP.
  Do **not** flash SYSTEM/RECOVERY or wipe/format USERDATA.
- Boot to Home screen, confirm wallpaper renders normally (no black wallpaper), leave screen awake
  and untouched while logging serial (`putty.log`) from `0 -> 420 s`.
- **PASS criteria**:
  1. `hakios: p1599-poster-prewarm: hook active (update=0 -> RequireScreenSleep=true)` at SpringBoard start.
  2. `hakios: p1599-poster-prewarm: update=0 RequireScreenSleep 0->1 AllowBattery=1 GracePeriod=300` (~44 s).
  3. Zero `PosterBoard` crashes (`0` crash-loops, normal lock/home wallpaper).
  4. Zero `p1598-act: ... op=execute ... update=0` or `prewarmWithCompletion:` during `300 -> 420 s` screen-on idle.
  5. No `~340 -> 390 s` CPU/GPU/thermal spike (no `+9 C` jump from `PosterBoard`/`CollectionsPoster`/`mediaserverd`).
