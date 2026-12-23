# Galaxy S9 (`starlte`) - P1605 Phase 3B-2 Bounded BIG3 C2 Powerdown + Warm-Reset Resume (Standalone BOOT-Only)

Stacked cleanly on confirmed **CI #39 (P1603-v2)** baseline (`079078e` / `732444a`).

- **Kernel branch**: `vuong4-design/s-kernel` @ `s9/p1605-psci-3b2-c2-big3` (`819ee245f2faa759306df0f2ddf7c7a204bafeb5`)
- **Installer branch**: `vuong4-design/sss9` @ `fix/s9-p1605-psci-3b2-c2-big3-installer`
- **Payload**: `scion-starlte-p1605-psci-3b2-c2-big3-boot-only.img` (BOOT partition only; reuses installed `#26` `SYSTEM` and existing `USERDATA`)
- **Receipt**: `P1605-PSCI-3B2-C2-BIG3-BOOT-ONLY.json`
- **Locked profile**: 280-byte `boot-args` (`c68=1`), `crash_diagnostics=false`, `ssh_debug=false`, `packaging_ref=54ae71c61be964582d2b97b5f3e5cee9fee481a9`

## Changes Included (Phase 3B-2: Real C2 Powerdown & Warm-Reset Resume on Single BIG3 Core)
1. **Samsung Exynos 9810 PMU/APM Wake-Bridge (`core13_off` / `core13_on`)**:
   - Implements the exact 3-register wake-bridge sequence from Samsung's Exynos 9810 `flexpmu_cal_cpu_exynos9810.h` for `BIG3` (`MPIDR 0x103`, bit 3): `GRP2_INTR_BID_ENABLE` (`0x14070200`), conditional `GRP1/2_INTR_BID_CLEAR` (`0x1407010c` / `0x1407020c`), and `PMU_EVENT_INTERRUPT_ENABLE_GRP2` (`0x14067f08`).
2. **Real Hardware C2 Powerdown (`0x00010000`) with Verified Warm-Reset Entry Point**:
   - Calls `PSCI_CPU_SUSPEND64(0x00010000, LowResetVectorBase_pa, 0)` on `BIG3` only (never `cpu 0`, never LITTLE, never `BIG0..2`, never cluster/system powerdown, never `CPU_OFF`).
   - Cleans `cpu_data_ptr` and `hakios_p1605_3b2` to PoC DRAM before SMC.
3. **GIC-400 (GICv2) MMIO Restore in `cpu_idle_exit(TRUE)`**:
   - On warm-reset resume (`LowResetVectorBase -> resume_idle_cpu -> arm_init_idle_cpu -> cpu_idle_exit(TRUE)`), runs `core13_on`, restores banked GICv2 MMIO CPU interface (`GICD_ISENABLER0`, `GICD_IPRIORITYR`, `GICC_APR0/PMR/BPR/CTLR` at `0x10101000` / `0x10102000`, zero GICv3 `ICC_*_EL1` reads), and calls `ClearIdlePop(TRUE)`.
4. **LITTLE Governor Supervisor & Fail-Safe**:
   - Strictly bounded to **3 trials** then permanently disarmed (`done = 1`).
   - While `BIG3` is in C2, LITTLE samples `PMU CLUSTER1_CPU3_STATUS` (`hakios_p8_m3_snapshot`) + `PSCI_AFFINITY_INFO64(0x103, 0)` and sends benign SGI `gic_v3_irq_signal(0x103)` to wake `BIG3` (with 6 s timeout fail-safe that clears `core13` bridge bits cleanly without panicking).

## PuTTY PASS Verification
- `p1605-3b2-meta: big3_cpu=6 phys=0x103 reset_match=1 entry_pa=0x8834ca000 resume_pa=0x8834cd000 bid_en0=0x... pmu_evt0=0x... pmu_before=0x.../0x100f0f mmio_err=0`
- `p1605-3b2: trials=3 reset_ok=3 inline_ok=0 err=0 timeout=0 rc=0 pmu_c2=0x880000 noncpu_c2=0x10000f pmu_after=0x100f0f aff_c2=... sgi=... min=...us avg=...us max=...us`
- Interactive verification after `p1605-3b2:`: touching/swiping shows `BIG3` (bit `0x40`) back in `fps: cpu: ... on cpus 0x78` and 0 panics.

## P1605-v2 Fixes & Resume-Path Diagnostics
- Fixed supervisor early-return when `want` drops while `in_c2 == 1` (`p1605_supervisor_step`).
- Fixed wake-bridge cleanup to restore saved initial bits (`bid_en_before` / `pmu_evt_before`) instead of unconditionally clearing bit 3.
- Added explicit `rc_valid` flag, multi-tick PMU snapshots (`pmu_t1`/`pmu_t3`/`pmu_t6`), read-only `cpu_inf0` (`0x1406087c`), and 7-stage warm-reset trace (`p1605-3b2-trace:`) plus `psci_smp_start_fault` readout (zero new MMIO writes).

## P1605-v3 (Option 1B: Single-Variable `CPU_INFORM_C2` + Full Mid-C2 & Post-Timeout Observability)
- Writes Samsung's `pmucal_powermode_hint(CPU_INFORM_C2 = 1)` to `0x1406087c` in `p1605_core13_off()` and restores exact saved `cpu_inform_before` in single-owner `hakios_p1605_core13_on()`.
- Adds read-only mid-C2 observability (`p1605-3b2-obs:`, `p1605-3b2-gic:`): `cpu_inf` at `t1`/`t6`, `pmu_cfg` at `t1`/`t6`, `GRP1/2_INTR_BID_ENABLE` and `UPEND` pre/post-SGI + `t3`/`t6`, `PMU_EVT` at `t1`, `gic_v2_target` lookup (`hakios_p1605_gic_v2_target_for_phys`), and BIG3 banked `GICD_ITARGETSR0`/`ISENABLER0`/`SPENDSGIR0`/`GICC_CTLR`/`PMR`.
- Keeps `hakios_p1605_resume_trace.armed == 1` on timeout and emits bounded `p1605-3b2-late:` updates if any resume stage, fault, or late return appears after 6 s.

## P1605-v4 (Option A: Single-Variable `< 4 GB` Trampoline Page for `PSCI_CPU_SUSPEND64` `entry_pa`)
- CI #46 (`putty-Ci46.log`, `putty_Ci46-addon.log`) verified that `CPU_INFORM_C2 = 1` physically powers `BIG3` OFF (`0x880000`) and GICv2 SGI wakes APM to power `BIG3` back ON (`0x100f0f`), yet raw 36-bit `LowResetVectorBase_pa` (`0x8834ca000 > 4 GB`) recorded `hits=0`.
- Allocates/maps one readback-verified 4 KB page at `tramp_pa < 0x100000000` (`kmem_alloc_contig` `< 4 GB`, fallback to unused `0xD7FFF000` `< 0xE0000000` via `ml_io_map_wcomb`), emits a 19-instruction AArch64 trampoline recording `hits`, `CurrentEL`, `MPIDR_EL1`, `SCTLR_EL1`, and `x0_in` into `tramp_pa + 0x80` before branching (`MOVZ/MOVK x16; BR x16`) to 64-bit `LowResetVectorBase_pa`, and passes `tramp_pa` as `PSCI_CPU_SUSPEND64` `entry_pa`.
- Logs `p1605-3b2-tramp:`, tracks `tramp_hits` / `tramp_el` in `p1605-3b2-late:`, and bumps `kern.hakios.p1605_psci3b2` to `version=4`.

## P1605-v5 (Step 1: Continuous BIG3-Only C2 Stress Test + Broadcast-Timer Wakeup + Circuit Breaker)
- CI #47 (`putty_Ci47.log`) passed **3/3** BIG3 hardware C2 powerdown (`0x880000`) and warm-reset resume (`0x100f0f`, `tramp hits=3`, `el=0x4`, `x0=0xbffff024` sanitized to `0`, `mask=0xfe`, `last=7`, `fault=0`, BIG3 active on `cpus 0x78` in 4/4 post-C2 render windows).
- Removes the 3-trial cap (`P1605_TRIAL_LIMIT = 0`) on `BIG3 (0x103)` ONLY while keeping every hard safety invariant (`C2 0x00010000` only, never LITTLE / `cpu 0` / cluster powerdown / `CPU_OFF`).
- Replaces 1 s forced SGI nudging with natural C2 residency + 20-40 ms fast-loop `p1605_3b2_fast_tick(now)` software broadcast-timer (`rtcPop`) & unpark wakeup + ABA-safe 3 s wake-watchdog circuit breaker (`tripped=1`/`done=1` permanently on any `smc_err != 0` or 3 s wakeup timeout, with full diagnostic dump).
- Saves and bit-exact restores BIG3 banked GIC-400 state (`GICD_IPRIORITYR0..7`, `GICD_ISENABLER0`, `GICC_PMR`, `GICC_BPR`) on every warm-reset resume.
- Logs `p1605-3b2-stress:` every 30 s (`att`, `rok`, `iok`, `err`, `to`, `nat`, `tmr`, `unp`, `rty`, `pmu_off`, `thits`, `c2_ms`, `min/avg/max`) and bumps `kern.hakios.p1605_psci3b2` to `version=5`.

## P1605-v6 (Step 2: All 4 BIG Cores `BIG0..BIG3` Core-Only C2 Powerdown + Multi-Core Safety)
- CI #48 (`putty-Ci48.log`, 427 s) passed **48/48** continuous `BIG3` C2 cycles (`rok=41`, `iok=7`, `err=0`, `to=0`, `rty=0`, `thits=41`, `pmu_off=229/229` at `0x880000`, `229.3 s` C2 residency, max `65.47 s` single sleep, BIG3 active in `46/49` post-C2 multi-frame render windows, 0 panics / 0 resprings).
- Extends core-only C2 (`0x00010000`) to all 4 BIG cores (`BIG0..BIG3`, `MPIDR 0x100..0x103`, `slot 0..3`) using Samsung Exynos 9810 verified per-core `CPU_INFORM[4..7]` (`0x14060870 + 4*slot`) and `GRP2_INTR_BID_ENABLE` / `PMU_EVT_GRP2` bits (`1u << slot`), serialized by an IRQ-disabled atomic spinlock (`bridge_lock`).
- Isolates per-core state in 64-byte cache-line-aligned `cores[4]` and upgrades the `< 4 GB` AArch64 trampoline to 21 multi-core-safe instructions writing each core's telemetry exclusively to `page + 0x80 + slot * 0x40` (`MPIDR_EL1 & 3`) before sanitizing `x0 = 0` and branching to `LowResetVectorBase_pa`.
- Per-core banked GIC-400 restore (`IPRIORITYR0..7`, `ISENABLER0`, `GICC_PMR`, `GICC_BPR`), per-core 20-40 ms broadcast-timer (`rtcPop`) + unpark wakeup + 3 s watchdog, and a global circuit breaker that immediately disarms C2 and wakes healthy sibling BIG cores if any core hits `smc_err != 0` or a 3 s timeout.
- Emits 30 s `p1605-3b2-stress:` (with `pmu4=N/M` all-4-BIG `0x880000` verification and `noncpu=0x...`) + `p1605-3b2-c2ms:` per-core residency lines and bumps `kern.hakios.p1605_psci3b2` to `version=6`.
- Keeps all safety invariants intact: strictly `BIG0..BIG3` (`cpu_id != 0`), never `cpu 0`, never LITTLE (`0x000..0x003`), never cluster powerdown/CPD (`CPU_INFORM_CPD=2` / `0x01010000` / `MAILBOX_APM2AP`), never `CPU_OFF`.

## P1605-v7 (Hardening: Formal Reserved Trampoline Memory + Pre-C2 Integrity Check + LITTLE Governor Pinning)
- CI #49 (`putty-Ci49.log` & `putty-Ci49-addon.log`, `47951ac`) validated all-4-BIG (`BIG0..BIG3`) hardware C2 powerdown (`att=67(11/10/3/43)`, `rok=66`, `iok=1`, `err=0`, `to=0`, `rty=0`, `thits=66`, `noncpu=0x10000f`, BIG die temperature dropped from `66.6 °C` to `58.0 °C`), while uncovering two concrete issues fixed in P1605-v7:
  1. **Formal `< 4 GB` trampoline memory carve-out & integrity guard**: Replaces the undeclared hardcoded `0xD7FFF000` fallback inside `DPU_POOL0` with a formally declared 64 KB reserved region `EXYNOS9810_MEM_PSCI_TRAMP` (`0xD7FF0000..0xD8000000`) in `socs/exynos9810/include/hakios.exynos9810_mem.h` (shrinking `EXYNOS9810_MEM_DPU_POOL0_END` to `0xD7FF0000`, still 15.94 MB > 12 MB `SCAN_SLOT`, and excluded from XNU VM `exynos9810_extra_ram`). Enforces compile-time `_Static_assert` consistency across header and driver, fail-closed `p1605_tramp_reserved_valid()` validation before writing, and pre-C2 `p1605_tramp_intact()` verification of the 21-instruction trampoline + magic header before every C2 entry (tripping the global circuit breaker and logging `corrupt` on any mismatch).
  2. **Fix 68 s / 154 s `cpufreq_gov` timer stall when `BIG0` enters C2**: `summary()` -> `measure_mhz(b)` previously ran `thread_bind(BIG0)` followed by `thread_bind(NULL)`, allowing `gov_thread`'s 40 ms `assert_wait_deadline` timer to sleep on `BIG0` right before `BIG0` entered C2. P1605-v7 pins `gov_thread` onto a LITTLE core (`p1605_3b2_pin_little()`) whenever BIG C2 is armed or active (`p1605_big_c2_busy()`), skips BIG `measure_mhz(b)` and `ocp_poll()` while BIG C2 is active, and saves/restores the caller's prior `thread_bind()` across `measure_mhz()` and `ocp_on_m3()`.
- Bumps `kern.hakios.p1605_psci3b2` to `version=7` (adding `pin_lit` and `corrupt` telemetry) and keeps all safety invariants intact (core-only C2 `0x00010000` on `BIG0..BIG3` only; never `cpu 0`, never LITTLE, never CPD, never `CPU_OFF`).

## P1605-v8 (Screen-Off All-4-BIG Core-Only C2 + Sub-ms Boost Unpark Wakeup)
- CI #50 (`putty-Ci50.log`, `feab976`, 372 s) passed **100%** of P1605-v7 checks (`entry_pa=0xd7ff0000`, `0` DPU errors, `365/372` continuous 1 s `cpufreq_gov` ticks with 0 stalls across 165 s of all-4-BIG C2, `att=110(43/31/17/19)`, `rok=104`, `iok=6`, `thits=104`, `err=0`, `to=0`, `rty=0`, `pmu4=120/120`, `noncpu=0x10000f`, `BIG` cooled from `74.0 °C` peak / `62.0 °C` pre-C2 down to **`50.4 °C`** with positive USB charging `+90..+131 mA` while screen-ON, `0` panics / `0` resprings, `26/26` post-C2 multi-frame render windows active on BIG), while revealing that screen-OFF idle (`t=305..362 s`, `on=0`, `G3D OFF`, `load=0%`) stayed in WFI at `56.0 °C` because `want` gated on `hakios_display_requested_on() == 1`.
- Introduces pure unit-tested policy helper `p1605_want_big_c2()`: first-time MMIO/trampoline init still waits for screen-ON boot settle (`display_requested_on == 1`), and once initialized (`mmio_ready == true`), allows `BIG0..BIG3` core-only C2 (`0x00010000`) during **both** screen-ON (`1`) and screen-OFF (`0`) idle whenever `hakios_p152_ready() && p1592_park.parked && !hakios_cpu_exit_mask`.
- Triggers immediate `p1605_3b2_fast_tick(now)` inside `boost(now)` right after `p1592_idle_force_unpark()` so touch or interactive screen-wake unparks and sends `P1605_WAKE_UNPARK_SGI` in `< 1 ms` instead of waiting for window end.
- Adds screen-OFF all-4-BIG PMU verification counter `off4=%u/%u` (`pmu_disp_off_all4_off_samples / pmu_disp_off_all4_samples`) to 30 s `p1605-3b2-stress:` logs and bumps `kern.hakios.p1605_psci3b2` to `version=8`.

## P1605-v9 / P1606 (Active Thermal Relief: Safe Mali-G72 GPU DVS + Thermal BIG Core Cap with Per-Slot C2)
- CI #51 (`putty-Ci51.log` + `putty-ci51-test-safari.log`, `7712682`) verified an **86-minute soak** of P1605-v8 (`t=1340..5193 s`, `att=785`, `rok=785/785`, `thits=785`, `err=0`, `to=0`, `rty=0`, `pmu4=4475/4475`, `off4=3235/3235`, `noncpu=0x10000f`, `0` panics / `0` resprings, steady `50.4-52.4 C` and `0 mA` battery drain during 54 min screen-OFF), while exposing active Safari YouTube 360p (`640x360` H.264, 20 fps) heating to **`87.0 C`** / `~4.1-4.3 W` (`BIG sum=160-248%`, `LITTLE sum=9-23%`, Mali-G72 locked at `950 mV` with `dvs=0` at `260 MHz` / `10-11%` busy).
- **Step 1 -- Conservative Mali-G72 GPU DVS (`BUCK6`) coexisting with P1597/P12 `g3d_sleep`**:
  - Enables `p1606_gpu_dvs_start()` on top of validated Samsung APM `G3D` (`DVFS 4`) voltages with `+37.5 mV` margin and a hard `700 mV` floor (`P1606_GPU_DVS_FLOOR_UV = 700000`, `P1606_GPU_DVS_MARGIN_UV = 37500`): `700 mV` (`0x40`) at `260/455 MHz`, `737.5 mV` (`0x46`) at `572 MHz`, `743.75 mV` (`0x47`) at `598 MHz` (`-250 mV` below fixed `950 mV`).
  - Preserves 100% coexistence with P1597/P1547 screen-ON/OFF `g3d_sleep` (`!p1606_gpu_dvs_active` allowance in `p1547_gpu_ready_locked()`): always raises `BUCK6` back to `950 mV` before `g3d_off()` reset and during `g3d_power_on()`, then rebases to `gov_vsel()` on wake; fail-closed fallback to `950 mV` (`dvs=0`) on any rail error or GPU job fault.
  - Logs `p1606-gpu-dvs: enabled=1 floor_mv=700 margin_uv=37500 ...` and per-OPP `B6OUT` mappings at boot, and reports live `target_mv` in `g3d-lab`.
- **Step 2 -- Thermal BIG Core Cap + Per-Slot P1605 C2 (`armed` 4-bit mask)**:
  - Caps recommended BIG cores (`p1606_therm_big_core_cap()`) using P1592's hysteresis-protected thermal ladder (`6 C` hysteresis, `20 s` hold): `L0/L1 (< 75 C) -> 4`, `L2/L3 (75-84 C) -> 2`, `L4 (>= 85 C) -> 1`, enforced across `decide_scion()`, `boost()`, and `boost_due()` so 20-30 fps video frames do not unpark thermally capped BIG slots or spin-wake `gov_thread`.
  - Converts `hakios_p1605_3b2.armed` to a 4-bit per-slot mask via `p1605_want_big_c2_mask()` (`0xC` = `BIG2..BIG3` in hardware C2 `0x00010000` at L2/L3; `0xE` = `BIG1..BIG3` in C2 at L4; `0xF` = all-4 BIG in C2 when idle-parked screen-ON or screen-OFF).
  - Adds `rec=%u` to 30 s `p1605-3b2-stress:` logs and bumps `kern.hakios.p1605_psci3b2` to `version=9` (`armed=0x%x`, `rec=%u`).

## P1605-v10 (Unlock Thermal BIG C2 >= 70 C + Bounded Samsung EL3 Inline-Abort Handling)
- CI #52 (`putty-Ci52.log`, `cbd54d8f`, `t=1..697 s`, 0 panics / 0 resprings / 0 GPU faults) verified Step 1 GPU DVS (`p1606-gpu-dvs: enabled=1 floor_mv=700`, `dvs=1`, `off_count=7 / wake_count=6 / wake_fail=0`) and dropped steady Safari YouTube temperatures by **`-6.4 C` BIG / `-6.4 C` LIT / `-7.2 C` G3D** (`80.9 C` peak vs `87.0 C` in CI #51) and battery draw by **`-120 mA` / `~-0.5 W`** (`-354 mA` vs `-474 mA`) while raising median playback FPS from `20 -> 30 fps` (`0` lost), while exposing two bugs fixed in P1605-v10:
  1. **Unlock thermal BIG C2 at `>= 70 C` (`p1605_p152_c2_ready()`)**: `hakios_p152_ready()` returns `0` whenever thermal state leaves `P152_NORMAL` (`>= 70 C`, `fps=30/20`), which left `armed=0` during the entire `t=391..678 s` hot video window (`att` frozen at `335` while `rec=2` and even `rec=0` until `big` cooled to `67.0 C`). P1605-v10 keeps pre-init gated on `hakios_p152_ready()` (`P152_NORMAL` + screen-ON), and once `mmio_ready == true`, keeps BIG C2 eligible across `RISING/WARM/HOT/CRITICAL` states (failing closed only on `P152_BLIND`), so thermally capped `BIG2..BIG3` (`rec=2`) and `BIG1..BIG3` (`rec=1`) actually enter hardware C2 `0x880000` during video playback.
  2. **Bounded Samsung EL3 inline-abort handling (`p1605_smc_rc_action()`)**: At `t=687 s` during touch-wake ACPM transition (`598 -> 1066 MHz`), `BIG1` trial #14 returned inline from `smc #0` cleanly (`tramp hits=13`, `timeout=0`, `pmu_after=0x100f0f`) with non-standard vendor `x0 = 0xC0220000` (`-1071513600`), permanently tripping the global circuit breaker. P1605-v10 still trips immediately on standard ARM DEN0022 PSCI error codes (`-1..-9`), timeouts, and trampoline corruption, while treating isolated non-standard EL3 inline-abort codes as bounded transient aborts (falling back to WFI for that cycle, logging `p1605-3b2-abort:`, tracking `abt=%u`, and tripping only if consecutive aborts reach `3`).
- Adds `abt=%u` to 30 s `p1605-3b2-stress:` logs and bumps `kern.hakios.p1605_psci3b2` to `version=10`.

## P1605-v11 / P1606-B (BIG C2 Wake-IRQ Attribution + Active Thermal Bus DVFS)
- CI #53 (`puttyCi53.log`, `c44cb46d`, 34-min soak / 27-min continuous Safari YouTube playback, 0 panics / 0 resprings / 0 GPU faults / 0 lost frames) verified **165,873 continuous hardware C2 cycles** (`rok=162,679`, `iok=3,192`, `abt=0`, `err=0`, `to=0`, `rty=0`, `BIG3` `1,791/1,791 = 100.0%` PMU `0x880000` at 56.8 s/sleep, `BIG2` `1,751/1,780 = 98.4%`), dropping same-window YouTube BIG temp to **`74.9 C` avg / `76.8 C` peak** (`-8.6 / -10.2 C` vs CI #51) and battery draw to **`-283 mA` (`1.16 W`, `-191 mA / -0.76 W` vs CI #51)**, with 27-min steady-state plateau at `78.5 C` avg / `-309 mA`.
- **Optimization A -- Per-Slot BIG C2 Wake-IRQ Attribution (`p1605-3b2-wakeirq:`)**:
  - CI #53 revealed `BIG2` (`cpu 5`) woke naturally at `103-138 Hz` (`165,812` natural wakes) during `rec=2` while `BIG3` (`cpu 6`) slept 56.8 s/cycle (`28` wakes in 26.5 min) and render thread had `0/1607` samples on `cpu 5/6`.
  - Hooks `hakios_p124_irq_observe()` in `xnu/files/cpu.c` to capture the very first acknowledged GIC INTID on each BIG core immediately after C2 exit (`p1605_record_wake_irq()`), classifying SGI/PPI/SPI and top-4 INTIDs in 30 s `p1605-3b2-wakeirq:` logs (while keeping `BIG2` in C2 so zero CI #53 savings are lost).
- **Optimization B -- Active Thermal Bus Relief (`P1606-B`: `MIF 1014 / INT 336`, `FSYS0 336` & `DISP 400` untouched)**:
  - When screen-ON, non-touch (`fingers == 0`), not in static-screen deep idle (`!p1594_bus_st.scaled`), and thermally warm (`p1592_therm.level >= 2`, `>= 75 C` hysteresis-protected) for `2` quiet 1 s ticks (`p1606_active_bus_eval()`), steps bus rails under `p1594_bus_lock` in strict Samsung Exynos 9810 ECT MINLOCK order:
    1. `MIF`: `1794 -> 1539 -> 1352 -> 1014 MHz` (`737.5 -> 600.0 mV`, `16.2 GB/s`, while `INT == 534 MHz`)
    2. `INT`: `534 -> 336 MHz` (`793.75 -> 656.25 mV`, well above `178 MHz` ECT MINLOCK and stock 1080p30 MFC QoS)
    3. `FSYS0`: untouched at `336 MHz` (zero ACPM domain-6 writes; routine UFS I/O and 5 s `var-flush` run safely without waking `P1606-B`)
    4. `DISP`: untouched at `400 MHz` (zero DECON underrun risk).
  - Decoupled from routine 20-30 fps DECON/Mali/MFC frames, UFS/`var-flush` (`P96D_SRC_UFS`), and unrelated `p1594_bus_wake_worker` runs (`p1606_bus_wake_req` gated); immediately restores in strict ECT MINLOCK order (`INT -> 534` first, then `MIF -> 1794`) on touch (`p1606_bus_wake_async()`), cooling below L2, display off, or handoff into P1594/P1596 static-screen deep idle (`676/178/200/134`), with fail-closed latch on any ACPM/FVP error.
- Logs `p1606-bus: entered active thermal DVFS ...` / `restored awake DVFS ...` and bumps `kern.hakios.p1605_psci3b2` to `version=11` (`bus1606=...`).

## P1607-v1 (Telemetry-Only Build: Compositor Frame Classifier & `mediaserverd` CPU Attribution)
- **Strictly identical kernel/policy to CI #57 (`51713f2`)**: zero diffs in `drivers/`, `xnu/`, `socs/`, and `profiles/` — C2, bus DVFS, CPU ceilings, and GPU DVS are unchanged so logs remain directly comparable to #57.
- **Compositor frame classifier (`userland/src/s9_p1607_gl_diag.h`, `userland/src/eagl.c`)**: emits 5 s `p1607-gl-cls:` and `p1607-gl-draw:` lines partitioning every presented frame into new video (`vid`, distinguishing 1 vs 2+ distinct video `IOSurfaceID`s, duplicate uploads, and attach vs bind source), UI-only refills (`ui_only`), identical zero-refill repeats (`z_rep`), and UI-changed zero-refill redraws (`z_chg`, `zmask`, draw #19 metadata `d19=...`).
- **`mediaserverd` & `backboardd` CPU attribution (`userland/src/cputop.c`, `mfc_decoder.c`, `audio_plugin.c`)**: adds `mediaserverd`, `backboardd`, and `MobileSafari` to `p141_focus()` (`p127141-cpu:`), emits 5 s top-5 `mediaserverd` thread deltas (`p1607-media-thr:`) on active load (`>= 10%`), logs 5 s MFC decode wrapper/NAL/ioctl/emit wall+CPU timing and non-suspending top-3 thread PC/LR snapshots (`p1607-mfc:`, `p1607-media-pc:`), and logs 5 s CoreAudio HAL `WriteMix` wall/write/thread-CPU counters (`p1607-audio:`), with zero new background threads or idle wakeups.
