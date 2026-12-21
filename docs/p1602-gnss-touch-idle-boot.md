# Galaxy S9 (`starlte`) — P1602 GNSS Zombie Fix, Hub Log Quiet & Boot-Quiet Touch Seed (Standalone BOOT-Only)

Stacked cleanly on hardware-verified **P1601 (CI #36)** (`a1cc99f` / `14d5488`) and **CI #34 (P1600)**.

- **Kernel branch**: `vuong4-design/s-kernel` @ `s9/p1602-gnss-touch-idle` (`a1a28d6b56e03e5b13163009bebef7d5a3647ead`)
- **Installer branch**: `vuong4-design/sss9` @ `fix/s9-p1602-gnss-touch-idle-installer`
- **Payload**: `scion-starlte-p1602-gnss-touch-idle-boot-only.img` (BOOT partition only; reuses installed `#26` `SYSTEM` and existing `USERDATA`)
- **Receipt**: `P1602-GNSS-TOUCH-IDLE-BOOT-ONLY.json`
- **Locked profile**: 280-byte `boot-args` (`c68=1`), `crash_diagnostics=false`, `ssh_debug=false`, `packaging_ref=54ae71c61be964582d2b97b5f3e5cee9fee481a9`

## Changes Included (on top of all P1601 + P1600 + P1599 + P1598 + P1597 optimizations)
1. **Fix 1A — Clean BCM4775 GNSS Shutdown (`gnssd` / `gnss_chip`)**:
   - Adds `gc_engine_off()` (`gnss_stop` + MEIF `GC_OFF` with `GC_RESET` fallback + `GnssPvtDataStart(0)`), called on both normal `locationd: STOP` and failed/cancelled bring-up whenever ESW/engine was touched, eliminating the zombie BCM4775 state-4 search loop observed in `putty-Ci36.log`.
2. **Fix 1B — Steady-State `shub: hub log:` UART Flood Suppression (`hakios.p1601_shub.h`)**:
   - Suppresses high-rate `SHUB_RPC_LOG` UART debug spam post-boot (`c68=1 && p152_ready() && !shub_log`) while preserving `gnss_post()` to `/dev/hakios-gnss`, `EXCEPTION` logs, and `ERR`/`FAIL`/`Reset`/`Panic`/`WDT`/`Crash`/`ASSERT` messages.
3. **Fix 2 — Zero-Side-Effect Boot-Quiet Touch Seed (`hakios.s6sy761.c` + `hakios.p1602_touch_quiet.h`)**:
   - Calls `hakios_exynos_cpufreq_touch()` once post-boot when `s6sy761` probed cleanly, I2C bus is healthy, `c68=1`, `p152_ready()`, 0 real touches, 0 fingers down, and `!irq_low()`.
   - Posts zero fake HID touch events to iOS and leaves `hakios.exynos_cpufreq.c` untouched, allowing `p1547-gpu-auto` (GPU OFF) and `p1601-shub` (accel `20 -> 200 ms`) to engage automatically ~80-85 s after boot even without a first user tap.

## PuTTY PASS Verification
- **Boot & automatic idle without touching the screen**:
  - `p1602-touch: boot-quiet seed applied (s6sy761 healthy, 0 touches, fingers=0)` around `t ~ 77 s`
  - `p1547-gpu-auto` -> GPU OFF (`mode=3`) + `p1601-shub: accel idle=200ms` around `t ~ 84-90 s` without needing a manual tap
  - `p1601-clock-idle: active` cutting Main Home Clock ticks (`98-99%`) + `p1601-gpu: quiet_grace_ms=1500` -> GPU OFF `>= 97%`
- **After `t ~ 200 s` (`gnssd` 3-minute session)**:
  - `p1602-gnss: engine_off` on stop or bring-up error; zero runaway `shub: hub log:` UART flood
  - Steady-state SoC cools below CI #34 (`54.8 C`) and CI #36 (`56.5 C`) on BOTH Main Home and Secondary screens with net positive battery current.
