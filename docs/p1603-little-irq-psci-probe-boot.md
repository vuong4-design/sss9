# Galaxy S9 (`starlte`) - P1603 Tier 1 Idle Thermal Tuning & Phase 3A Read-Only PSCI Probe (Standalone BOOT-Only)

Stacked cleanly on hardware-verified **CI #37 (P1602)** (`a1a28d6` / `c70dc00`).

- **Kernel branch**: `vuong4-design/s-kernel` @ `s9/p1603-little-irq-psci-probe` (`079078efbf7645eb3201d52d926f63ce9969125a`)
- **Installer branch**: `vuong4-design/sss9` @ `fix/s9-p1603-little-irq-psci-probe-installer`
- **Payload**: `scion-starlte-p1603-little-irq-psci-probe-boot-only.img` (BOOT partition only; reuses installed `#26` `SYSTEM` and existing `USERDATA`)
- **Receipt**: `P1603-LITTLE-IRQ-PSCI-PROBE-BOOT-ONLY.json`
- **Locked profile**: 280-byte `boot-args` (`c68=1`), `crash_diagnostics=false`, `ssh_debug=false`, `packaging_ref=54ae71c61be964582d2b97b5f3e5cee9fee481a9`

## Changes Included (on top of all P1602 + P1601 + P1600 + P1599 + P1598 + P1597 optimizations)
1. **1A - `s6sy761` Screen-ON Adaptive Idle Polling (`hakios.s6sy761.c` + `hakios.p1602_touch_quiet.h`)**:
   - Preserves hardware-safe polled mode (never enables unverified `s6sy761_irq=1` EINT_GPA1 wake) while relaxing Screen-ON poll cadence from `4 ms (250 Hz)` to `20 ms (50 Hz, -80% idle wakeups)` when `c68=1 && p152_ready() && display_on && input_quiet && !any_finger_down && !irq_low()`. Snaps back to `4 ms` immediately on any touch or IRQ.
2. **1B - Qualified LITTLE `CPUCL0` `455 MHz / 593.75 mV` Deep-Idle Floor (`hakios.p1603_little_idle.h`, `hakios.exynos_cpufreq.c`, `hakios.exynos_acpm.c`)**:
   - Official Exynos 9810 FVMAP level (`-43.75 mV` vs `598 MHz / 637.5 mV`), active only when `c68=1 && gov_policy==2 && p152_start_done && p152_ready && ufs_safe && !ufs_block && !ufs_busy && input_quiet && big_parked && fingers==0 && !interactive && boost_floor==0 && lit_load<=40 enter / <=58 stay hysteresis && !pilot_busy && !faulted`.
   - Uses dedicated `hakios_p1603_lit455_set()` transport, preserving legacy `hakios_acpm_request()` P127544 interlock verbatim and permanently falling back to `598 MHz` on any APM error.
3. **1C - `SpringBoard` `hi_pump()` Quiet Cadence (`s9_p1601_clock_idle.h` + `s9_home_idle.inc`)**:
   - Stretches `hi_pump()` main-queue timer from `1 s` to `5 s` (`-80%` UIWindow/CALayer walks & `hi:` UART lines) when Home is visible, untouched `>= 10 s`, and no manual gate or auto trial is active; snaps back to `1 s` immediately on input/gate/trial.
4. **Phase 3A - Read-Only PSCI Capability Probe (`hakios.p1277_idle.h`)**:
   - Runs automatically once at boot under `c68=1` via strict read-only SMC whitelist (`PSCI_VERSION`, `PSCI_FEATURES` for `CPU_SUSPEND64`/`CPU_OFF`/`SYSTEM_SUSPEND64`/`STAT_RESIDENCY64`, and `PSCI_AFFINITY_INFO64` for `BIG0` MPIDR `0x100`). Logs `p1603-psci:` to UART and exports read-only sysctl `kern.hakios.p1603_psci_probe`. **Never invokes `CPU_SUSPEND`, `CPU_OFF`, or `SYSTEM_SUSPEND`.**

## PuTTY PASS Verification
- **Phase 3A PSCI probe (at boot)**:
  - `p1603-psci: conduit=SMC_EL2_possible ver=0x... cpu_suspend=0x...(signed=...,osi=...,ext=...) cpu_off=0x... sys_suspend=0x... stat_res=0x... aff_big0=0x... suspend_called=0`
- **Tier 1 idle engagement (post-boot `t ~ 80-95 s`, untouched)**:
  - `p1602-touch: boot-quiet seed applied` -> `p1603-touch: idle_poll_ms=20 active_poll_ms=4 irq_mode=polled_adaptive`
  - `p1603-lit455: active floor=455000kHz uv=593750uV fallback=598000kHz hyst=40/58` (with LITTLE dropping to `455 MHz` in `cpufreq_gov` summaries when idle, zero APM errors)
  - `hakios: p1603-hi-quiet: pump_idle_s=5 active_s=1 quiet_s=10` (steady-state `hi:` lines at ~5 s cadence)
- **Thermal & Power**:
  - Steady-state SoC cools below CI #37 (`big 53.8 C / lit 53.0 C`), GPU OFF `>= 97%`, battery net positive (`> 0 mA`), touch and UI instant on tap.
