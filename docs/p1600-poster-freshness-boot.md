# P1600 Option C: Fix PosterBoard Empty StaticDescriptors False-Stale Bug (BOOT only)

This standalone **BOOT-only** build stacks **P1600 Option C** on top of the hardware-verified
**P1599 Option A-v2** (`ce56aca3`) and **P1598 2C** (`837004c`) baseline.

- **Kernel source branch**: `s9/p1600-poster-freshness` (`fd581fb9f08b791dc5833fdc8f8dff57096ec43c`)
- **Installer branch**: `fix/s9-p1600-poster-freshness-installer`
- **Packaging commit**: `54ae71c61be964582d2b97b5f3e5cee9fee481a9`
- **Reuses**: existing #26 `SYSTEM` partition and `USERDATA` partition (zero SYSTEM/USERDATA changes).
- **Locked 280-byte boot-args**: `c68=1`, `crash_diagnostics=false`, `ssh_debug=false`.

## What Changed vs Option A-v2 (CI #33)

1. **`libhakios.profiler.dylib` (PosterBoard only; excluded from `backboardd` embedded `libhakios.dylib`)**:
   - Adds pure-C `userland/src/p1600_poster_freshness.c` (`-lobjc` only, zero `-fobjc-arc`, zero ARC weak-ref helpers, zero `__TEXT` patching).
   - Fail-closed against iOS 16.5 (`20F66`) `PosterBoard.framework`:
     - `LC_UUID = 9c2136c2-e640-31c9-8b01-dee1a4e3926a`
     - Exact unslid IMP `0x1c0a22108` for `-[PBFPosterExtensionStoreCoordinator determineRefreshStateWithContext:]` (`@24@0:8@16`)
     - Method ownership check (`class_copyMethodList`) and runtime selector encoding checks verified directly against `dyld_shared_cache_arm64` (including `staticDescriptorStoreCoordinatorsWithError:` -> `@24@0:8o^@16`).
   - Fixes Apple's false-stale bug at `0x1c0a222a0`: ONLY when `component == @"PBFDataComponentStaticDescriptors"`, Apple returned `needsRefresh == YES` with exact reason `"No persistent identifier; an update is needed!"`, extension plist declares `0` static descriptor identifiers (`pbf_staticDescriptorIdentifiers`), AND `staticDescriptorStoreCoordinatorsWithError:NULL` has `0` entries, returns a fresh autoreleased `PBFDataRefreshState` with `needsRefresh = NO` (`"Static descriptors are up to date!"`).
   - Does **not** alter `DynamicDescriptors` or `RefreshIfEmpty` or extensions that actually declare static descriptors.
2. **`libhakios.sb.dylib` (SpringBoard)**:
   - Same **P1599 Option A-v2** criteria and witness (`p1599-poster-prewarm-v2:`). The log records only the readback of `Priority` after the update, not the replaced value.
3. **CI Audit**:
   - Verifies `/redwood/lib/libhakios.profiler.dylib` contains BOTH `p1598-cache:` AND `p1600-freshness:` as a regular ARM64 Mach-O dylib in `root.apfs`.
   - Verifies `/redwood/lib/libhakios.sb.dylib` contains `p1599-poster-prewarm-v2:` as a regular ARM64 Mach-O dylib in `root.apfs`.
   - Emits receipt `P1600-POSTER-FRESHNESS-BOOT-ONLY.json`.

## Flash & Verification (PuTTY)

- Flash `scion-starlte-p1600-poster-freshness-boot-only.img` to **BOOT only** in TWRP.
- Expected witnesses in `putty.log`:
  1. `p1600-freshness: pid=... at=... status=ACTIVE target=PBFPosterExtensionStoreCoordinator unslid=0x1c0a22108` at PosterBoard startup (~26 s).
  2. `hakios: p1599-poster-prewarm-v2: hook active (...)` and `update=0 Delay 0->86400 GracePeriod 300->3600 RequireScreenSleep 0->1 RunOnAppForeground 1->0 AllowBattery 1->0 Priority Maintenance` at SpringBoard (~44 s).
  3. Zero crashes, normal wallpaper/lockscreen (no black wallpaper regression), flat ~55-58 C idle thermal floor, net positive charging current.
  4. On any `APP_CHANGE`, manual, or overnight `PosterBoard` refresh, `p1600-freshness: ... fixed=... plist=0 store=0 reason=Static_descriptors_empty_up_to_date` and zero false-stale reload loops for 0-static-descriptor extensions.
