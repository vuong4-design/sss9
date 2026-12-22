# Galaxy S9 (`starlte`) - P1604-v2 Phase 3B-1 Bounded BIG3 PSCI Standby Probe + GICv2-Safe Reset Metadata (Standalone BOOT-Only)

Stacked cleanly on hardware-verified **CI #39 (P1603-v2)** (`079078e` / `732444a`).

- **Kernel branch**: `vuong4-design/s-kernel` @ `s9/p1604-psci-3b1-standby` (`f1e0426bf4f94e85f7b0c3672514f69d1e79a1fe`)
- **Installer branch**: `vuong4-design/sss9` @ `fix/s9-p1604-psci-3b1-standby-installer`
- **Payload**: `scion-starlte-p1604-psci-3b1-standby-boot-only.img` (BOOT partition only; reuses installed `#26` `SYSTEM` and existing `USERDATA`)
- **Receipt**: `P1604-PSCI-3B1-STANDBY-BOOT-ONLY.json`
- **Locked profile**: 280-byte `boot-args` (`c68=1`), `crash_diagnostics=false`, `ssh_debug=false`, `packaging_ref=54ae71c61be964582d2b97b5f3e5cee9fee481a9`

## Changes Included (P1604-v2, fixing CI #41 GICv3 sysreg trap on GICv2 Exynos 9810)
1. **GICv2-Safe Metadata Capture (`p1604-3b1-meta:`)**:
   - Exynos 9810 uses **GICv2 (GIC-400, MMIO `GICC_*`)**, NOT GICv3 `ICC_*_EL1` system registers (which caused CI #41 panic `instr=d538cca9 = MRS ICC_SRE_EL1, ESR 0x02000000` on `MPIDR 0x103` before `PSCI_CPU_SUSPEND64` was ever called).
   - Removes all `ICC_*_EL1` reads completely and instead records `ID_AA64PFR0_EL1` (`gic_sysreg`), `SCTLR_EL1`, `TCR_EL1`, `CNTV_CTL_EL0`, and live `BIG3` warm-reset physical vectors (`reset_handler`, `resume_idle_pa`, `low_reset_pa`, `reset_match`).
2. **Phase 3B-1 Strictly Bounded `PSCI_CPU_SUSPEND64` Standby (`StateType == 0`) Probe on Single `BIG3` Core (`MPIDR 0x103`, `cpu_id != 0`)**:
   - Arms automatically once post-boot when `c68=1 && p152_ready() && p1592_park.parked && display==1 && !hakios_cpu_exit_mask`.
   - Executes at most **3 core-standby (`0x00000000`)** calls and **1 cluster-standby (`0x01000000`)** call when `!irq_pending && deadline - now >= 5 ms`, then disarms permanently (`done = 1`).
   - Emits `p1604-3b1-meta:` and `p1604-3b1-first:` immediately after the very first `BIG3` wake, followed by `p1604-3b1:` once all 3+1 trials finish.
   - Enforces compile-time & runtime `StateType == 0` guard (`(power_state & (1u << 16)) == 0`): **never calls powerdown (`C2 0x00010000`)**, **never calls `PSCI_CPU_OFF`**, and **never runs on `cpu_id == 0`**.

## PuTTY PASS Verification
- `p1604-3b1-meta: big3_cpu=6 phys=0x103 gic_sysreg=0 pfr0=0x... reset_handler=0x... resume_idle_pa=0x... low_reset_pa=0x... reset_match=1 sctlr=0x... tcr=0x... cntv_ctl=0x...`
- `p1604-3b1-first: core_standby(0x0)=.../1 rc=... us=... powerdown_called=0`
- `p1604-3b1: core_standby(0x0)=.../3(rc=...,min=...us,avg=...us,max=...us) clus_standby(0x01000000)=.../1(rc=...,us=...) powerdown_called=0`
- Zero panics, zero watchdogs; all CI #39 baselines preserved.
