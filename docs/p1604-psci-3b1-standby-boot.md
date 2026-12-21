# Galaxy S9 (`starlte`) - P1604 Phase 3B-1 Bounded BIG3 PSCI Standby Probe + Reset/GICv3 Metadata (Standalone BOOT-Only)

Stacked cleanly on hardware-verified **CI #39 (P1603-v2)** (`079078e` / `732444a`).

- **Kernel branch**: `vuong4-design/s-kernel` @ `s9/p1604-psci-3b1-standby` (`3ec0d3da2bab25e716999098afbf8dc6928c86e2`)
- **Installer branch**: `vuong4-design/sss9` @ `fix/s9-p1604-psci-3b1-standby-installer`
- **Payload**: `scion-starlte-p1604-psci-3b1-standby-boot-only.img` (BOOT partition only; reuses installed `#26` `SYSTEM` and existing `USERDATA`)
- **Receipt**: `P1604-PSCI-3B1-STANDBY-BOOT-ONLY.json`
- **Locked profile**: 280-byte `boot-args` (`c68=1`), `crash_diagnostics=false`, `ssh_debug=false`, `packaging_ref=54ae71c61be964582d2b97b5f3e5cee9fee481a9`

## Changes Included (on top of all CI #39 / P1603-v2 + P1602 + P1601 + P1600 + P1599 + P1598 + P1597 optimizations)
1. **Phase 3B-1 - Strictly Bounded `PSCI_CPU_SUSPEND64` Standby (`StateType == 0`) Probe on Single `BIG3` Core (`MPIDR 0x103`, `cpu_id != 0`)**:
   - Arms automatically once post-boot when `c68=1 && p152_ready() && p1592_park.parked && display==1 && !hakios_cpu_exit_mask`.
   - Executes at most **10 core-standby (`0x00000000`)** calls and **1 cluster-standby (`0x01000000`)** call inside `BIG3`'s idle loop only when `!irq_pending && deadline - now >= 5 ms`, then disarms permanently (`done = 1`).
   - Enforces compile-time & runtime `StateType == 0` guard (`(power_state & (1u << 16)) == 0`): **never calls powerdown (`C2 0x00010000`)**, **never calls `PSCI_CPU_OFF` (`sleep_cores=1` remains permanently blocked)**, and **never runs on `cpu_id == 0` (boot CPU)**.
2. **Phase 3B-2 Qualification Telemetry (`p1604-3b1-meta:`)**:
   - Captures live `BIG3` warm-reset handler and resume vector physical addresses (`reset_handler`, `resume_idle_pa`, `low_reset_pa`, `reset_match`) plus live `SCTLR_EL1`, `TCR_EL1`, `ICC_SRE_EL1`, `ICC_PMR_EL1`, `ICC_BPR1_EL1`, `ICC_IGRPEN1_EL1`, and `CNTV_CTL_EL0` values needed to write a verified GICv3 + timer restore path for Phase 3B-2 (`C2 0x00010000` powerdown).
   - Exports read-only sysctl `kern.hakios.p1604_psci3b1` and logs two concise UART lines (`p1604-3b1-meta:` and `p1604-3b1:`) once `done == 1`.

## PuTTY PASS Verification
- **Warm-reset & GICv3 metadata (once post-boot after BIG parking)**:
  - `p1604-3b1-meta: cpu=... phys=0x103 reset_handler=0x... resume_idle_pa=0x... low_reset_pa=0x... reset_match=1 sctlr=0x... tcr=0x... icc_sre=0x... icc_pmr=0x... icc_bpr1=0x... icc_igrpen1=0x... cntv_ctl=0x...`
- **PSCI standby probe summary**:
  - `p1604-3b1: cpu=... phys=0x103 core_tries=10 core_ok=... core_err=... core_last_rc=0x... clus_tries=1 clus_ok=... clus_err=... clus_last_rc=0x... min_us=... max_us=... total_us=... powerdown_called=0`
- **Safety & Baseline Regression Checks**:
  - Zero panics, zero watchdogs, zero `BIG3` stalls; `powerdown_called=0`.
  - All CI #39 baselines hold: LITTLE `455 MHz / 593.75 mV` (`40/58%` hysteresis, `rev lit = 0/s`), `s6sy761` 20 ms idle poll, `hi_pump` 5 s, GPU OFF `>= 97%`, battery net positive (`> 0 mA`), touch and UI instant.
