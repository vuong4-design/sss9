# Galaxy S9 (`starlte`) — P1601 Combined Idle Thermal Optimization (Standalone BOOT-Only)

Stacked cleanly on verified **CI #34 (P1600 Option C + P1599 Option A-v2 + P1598 2C + P1597)**.

- **Kernel branch**: `vuong4-design/s-kernel` @ `s9/p1601-home-idle-thermal` (`a1cc99f2b75a22f8926571231b76340fe4c21348`)
- **Installer branch**: `vuong4-design/sss9` @ `fix/s9-p1601-home-idle-thermal-installer`
- **Payload**: `scion-starlte-p1601-home-idle-thermal-boot-only.img` (BOOT partition only; reuses installed `#26` `SYSTEM` and existing `USERDATA`)
- **Receipt**: `P1601-HOME-IDLE-THERMAL-BOOT-ONLY.json`
- **Locked profile**: 280-byte `boot-args` (`c68=1`), `crash_diagnostics=false`, `ssh_debug=false`, `packaging_ref=54ae71c61be964582d2b97b5f3e5cee9fee481a9`

## Changes Included
1. **Package 1 — SpringBoard Main Home Clock Idle (`libhakios.sb.dylib`)**:
   - Throttles **only** `+[SBHClockApplicationIconImageView _timerFired:]` to minute-accurate cadence (~1/60 Hz on wall-clock minute boundary) when Home is visible and untouched >= 3 s.
   - Fails open in 0 ms to full 10 Hz on touch/input, scene change, hook loss, or manual override.
   - Eliminates the 10 Hz Main Home displayLink storm (`+11.9 C`, `-202.5 mA`, `35% backboardd`, `0% GPU OFF`).
2. **Package 2A — SHUB Stationary Accelerometer Idle & Debug Log Trim (`hakios.ssp.c`)**:
   - Throttles `SSP_ACCEL` (sensor 0) from `20 ms (50 Hz)` to `200 ms (5 Hz)` when post-boot settled, `c68=1`, sole `backboardd` reader, `input_quiet`, and stationary >= 3 s; restores `20 ms` immediately on touch, motion, second reader, GNSS, rate request, or fault.
   - Suppresses high-frequency steady-state `shub: hub says:` UART debug prints (`Sensor_`, `MG-`, `CPUART:`, `[SSP_MCU]`) post-boot unless `shub_log=1` or fault/reset text.
   - Leaves `P1555`/`P1592`/`P1593` `SSP_MAG` contracts intact.
3. **Package 2B — Non-Interactive GPU Idle Grace Trim (`hakios.mali.c`)**:
   - Trims single-frame non-interactive Mali GPU idle grace from `5000 ms` to the existing `1500 ms` hardware floor when `input_quiet == true` and prior OFF/wake health is proven, while preserving full `5000-15000 ms` interactive grace and leaving all CPU/MIF/thermal/ACPM/MFC policy files untouched.

## Flashing (TWRP / BOOT-only)
1. Flash `scion-starlte-p1601-home-idle-thermal-boot-only.img` to the **Boot** partition only.
2. Do **not** wipe `SYSTEM` or `USERDATA`.

## PuTTY PASS Verification
- **Boot witnesses**:
  - `hakios: p1601-clock-idle: active target=SBHClockApplicationIconImageView quiet_ms=3000 idle_cadence=minute fail_open=1`
  - `p1600-freshness: status=ACTIVE` and `p1599-poster-prewarm-v2:`
  - `p1601-shub: accel idle=200ms (saved=20ms) stationary=1 quiet=1`
  - `p1601-gpu: quiet_grace_ms=1500 floor=1500 interactive_preserved=1`
- **Main Home screen (page 1 with Clock icon, untouched 3-5 min)**:
  - `hi: link=3 ... p1601_clock_cut=51` (or `52`), `forwarded=0` (1 every 60 s on minute change)
  - GPU enters sustained `OFF`, SoC stays ~`51-54 C` (down from `67.7 C`), battery stays net positive (no `-202 mA` discharge)
  - Touching/swiping Home restores `10 Hz` immediately (`p1601_clock_cut=0`) and `p1601-shub: accel restored=20ms`
- **Secondary Home screen (untouched 3-5 min)**:
  - `backboardd` CPU drops from `~11%` toward `~2-4%`, GPU OFF rises from `91.2%` toward `96-98%`, SoC cools below CI #34's `54.4-55.8 C`.
