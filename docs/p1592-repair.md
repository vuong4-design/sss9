# P1592 / Rev15.2.72 Paired Installer Release

- **Kernel branch**: `vuong4-design/s-kernel` -> `s9/p15-2-72-thermal-hysteresis`
- **Pinned kernel SHA**: `b518ad3ae9505674eaeabf37b273707e8e27556c` (`tools/p1592-kernel.sha`)
- **Installer branch**: `vuong4-design/sss9` -> `fix/s9-p1592-installer` (`package.json` `15.2.72`)
- **Boot-arg budget**: exact 280-byte `c68=1` unchanged; P1590 and P1591 branches remain untouched for rollback.

## Summary of Changes
1. **LITTLE A55 idle floor (`598 MHz`)**: lowers A55 floor from `1053 MHz` to `598 MHz` when native UFS is active and not blocking (`p1592_little_idle_floor`), preserving the `455 MHz` ACPM EPERM guard and UFS restore path.
2. **BIG M3 static-idle soft-park**: uses existing `cores_set()` (`sched_perfcontrol_update_recommended_cores`, zero PSCI `CPU_OFF`) to steer idle/background work onto the 4 LITTLE A55 cores after `3 s` quiet + low load, with sub-ms unpark in `boost()` on touch/frame and instant unpark on load rise.
3. **Early 4-step lower-only SoC thermal ceiling ladder**: `70/75/80/85 C` (`1261/1066/858/650 MHz` BIG, `1456/1248/1053 MHz` LITTLE from L2+) with `6 C` hysteresis, `20 s` hold, and `8` cool dwell readings.
4. **Screen-ON magnetometer (`SSP_MAG`) idle rate reduction**: drops sole-`backboardd` boot-rate `SSP_MAG` to `200 ms` (5 Hz) via existing `SSP_CHANGE_DELAY` worker path without mutating `p1555_mag_stats`.
5. **Safe SoC thermal hysteresis re-arm for `900 mA` input lease**: raises SoC rollback trip under `p1591_input_profile` from `67 C` to `70 C` and re-arms automatically after a verified thermal-only rollback (`guard=64`) once `SoC <= 64 C`, `battery <= 37 C`, and `AICL` is healthy for `15 s` (max `16` re-arms/boot). All battery, voltage, CC/WATER (`0x36`), and `CNFG_02 <= 450 mA` guards remain strict.

## Host Evidence Verification (Physical Galaxy S9)
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\s9-rev1592-auto.ps1 -Port COM125
```
Expected read-only sysctls:
- `kern.hakios.p1592_revision = 1592`
- `kern.hakios.p1592_thermal_stats` showing `enabled=1`, `lit_floor_khz=598000`, `big_rec=0` during static idle (`4` during touch/load), `park_count > 0`, `unpark_count >= 0`
- `kern.hakios.p1591_charger_stats` showing `enabled=1`, `input_ma=900`, `rearms` incrementing if a thermal rollback cools below `64 C` for `15 s`
