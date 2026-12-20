# P1599 Option A-v2: Full Deferral of PosterBoard Boot Prewarm (BOOT only)

This build pairs `s9/p1599-poster-prewarm-sleep` (`ce56aca3bb95b59f9fec726e61b4dfef72f9f80a`,
branched directly from stable CI #30 `837004c`) with the exact **diagnostics OFF + bundled SSH OFF**
standalone BOOT-only profile, reusing **#26 SYSTEM** and existing warm **USERDATA**.

## Scope (Option A-v2)
CI #32 proved that setting `RequireScreenSleep=true` alone was overridden by `dasd` at
`t_reg + 300 s` (`346.62 s`) because `update == 0` still carried `Delay=0`, `GracePeriod=300`,
`RunOnAppForeground=true`, `AllowBattery=true`, and `Priority="Utility"` — whereas `overnight`
(`update == 1`, `Delay=86400`, `AllowBattery=false`, `RequireScreenSleep=true`, no
`RunOnAppForeground`) never fired across the entire 871.5 s run.

1. **SpringBoard `libhakios.sb.dylib` (`userland/src/inject_sb.c`)**:
   - Hooks `-[SBPosterBoardUpdateManager _criteriaForUpdate:]` (iOS 16.5 `20F66` unslid
     `0x1c4e2bd2c`, exact type encoding `@24@0:8q16`, fail-closed).
   - For `update == 0` (`com.apple.springboard.posterboardupdate.prewarm`) only, when the returned
     object is an XPC dictionary (`xpc_get_type(criteria) == &_xpc_type_dictionary`), rewrites:
     - `Delay = 86400` (24 h, matching `overnight`)
     - `GracePeriod = 3600` (replaces 300 s boot deadline)
     - `RequireScreenSleep = true`
     - `RunOnAppForeground = false`
     - `AllowBattery = false`
     - `Priority = "Maintenance"`
   - Leaves `overnight` (`update == 1`), `APP_CHANGE` (`update == 2`), wallpaper rendering, and
     `PosterBoard` untouched.
2. **Unchanged / Audited**:
   - `libhakios.profiler.dylib` (`P1598_TRACE=1`) remains identical to stable CI #30 (zero
     `objc_storeWeakOrNil`, zero PosterBoard changes).
   - CI audits both `/redwood/lib/libhakios.profiler.dylib` (`p1598-cache:`) and
     `/redwood/lib/libhakios.sb.dylib` (`p1599-poster-prewarm-v2:`) as regular ARM64 Mach-O dylibs
     inside BOOT `root.apfs`.

## Flash & Passive Verification Checklist (`0 -> 420 s`, screen awake)
- Flash `scion-starlte-p1599-poster-prewarm-sleep-boot-only.img` to **BOOT only** in TWRP.
- **PASS criteria**:
  1. `hakios: p1599-poster-prewarm-v2: hook active (...)` at SpringBoard start.
  2. `hakios: p1599-poster-prewarm-v2: update=0 Delay 0->86400 GracePeriod 300->3600 RequireScreenSleep 0->1 RunOnAppForeground 1->0 AllowBattery 1->0 Priority Utility->Maintenance` (~44 s).
  3. Zero `PosterBoard` / `SpringBoard` crashes; normal lock/home wallpaper.
  4. Zero `p1598-act: ... op=execute ... update=0` or `prewarmWithCompletion:` across `300 -> 420 s+`.
  5. Complete disappearance of the `~340 -> 395 s` CPU/GPU/+8 C thermal spike.
