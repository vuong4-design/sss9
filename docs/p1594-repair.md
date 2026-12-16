# S9 P1594 / Rev15.2.74 — Static-Screen ACPM Bus DVFS, Idle MFC Gate & Storm Containment

## Paired Branches & Source Lock
- Installer branch (`vuong4-design/sss9`): `fix/s9-p1594-installer` (package `15.2.74`)
- Kernel branch (`vuong4-design/s-kernel`): `s9/p15-2-74-idle-bus-dvfs` (`0a364ebd024b6162cdb88809b996160f6cabc25e`)
- Boot-args: unchanged (`280 / 280` bytes, `c68=1`)

## Summary of Changes
1. **Sticky foreground accounting & non-interactive BIG M3 soft-park (`hakios.p1594_bus.h`, `hakios.exynos_cpufreq.c`)**: Retains the last valid `p1566_fg` sample across transient `p1567` context-switch invalidations (`P1594_FG_STICKY_WINDOWS = 50`), eliminating false BIG M3 unparks during static idle and keeping BIG M3 soft-parked (`big_rec = 0`) across non-interactive background storms (`PosterBoard` / `*PosterExtension`), with immediate `0 ms` wake on touch or moving frames.
2. **BIG M3 `598 MHz` idle floor & `295-475 s` storm ceiling**: Lowers BIG M3 static-idle floor from `650000` to `598000` kHz (lowest APM DVFS 3 OPP) while soft-parked, and clamps non-interactive background bursts to `598000` kHz BIG and `832000` kHz (`715000` kHz when SoC `>= 60 C`) LITTLE to prevent `>= 2.0 C/s` `RAPID_RISE` thermal stops while preserving `p1565_window.little_cap = 1053000`.
3. **Idle MFC clock/RISC/QCH gate (`hakios.exynos_mfc.c`)**: Halts MFC RISC (`MFC_OFF = 1`, `RISC_ON = 0`), switches `CMU_MFC` `MFC_BUS_USER` to 26 MHz OSCCLK, enables auto-QCH across `CMU_MFC` (`0x300C..0x3058`), and releases manual `CMU_TOP` `CLKCMU_MFC_BUS` `TOP_GATE` whenever `mfc_opens == 0` (including after boot `self_test()`), restoring clocks and preserved firmware synchronously on `/dev/hakios-mfc` open or P127545 probe.
4. **Synchronized static-screen ACPM bus DVFS (`INT`, `DISP`, `FSYS0`)**: When `fb_psr` has masked TE `>= 1000 ms`, Mali G3D is OFF, MFC is idle, and UFS has no in-flight I/O for 4 consecutive 1 s windows, steps `DISP` `400 -> 200 MHz` (`581.25 mV`), `INT` `534 -> 336 -> 178 MHz` (`581.25 mV`), and `FSYS0` `336 -> 200 -> 134 MHz` (`600.00 mV`). Restores synchronously with race-free `p1594_bus_active` synchronization before DECON `psr_wake()`, Mali `g3d_power_on()`, or MFC `mfc_open()`, and asynchronously on touch/moving frames. `MIF` DVFS and `PSCI CPU_OFF` remain untouched.
5. **Near-full warm charger relief (`hakios.p1551_input.h`)**: Steps `MAX77705` `900 mA` input lease back to `475 mA` when battery `>= 99.0%` (`>= 4.315 V`) and SoC `>= 58 C` (or battery `>= 37.5 C`), re-arming with hysteresis once cooled or discharged below `97.5%`.
6. **Host verification**: `tools/s9-rev1594-auto.ps1` verifies `kern.hakios.p1594_revision=1594` and captures/asserts `kern.hakios.p1594_bus_stats` (`bus_fault=0`).
