# P1591 / Rev15.2.71 paired build

Installer branch `fix/s9-p1591-installer`; kernel `s9/p15-2-71-charger-vsafe0v`, pinned by `tools/p1591-kernel.sha` (`251af2c6659992affeca23e6ea9f417e544a4833`). Same `c68=1` 280-byte packed boot arguments as P1590; keep `metal=true`, `fps=false`, `tweaks=true`, `time_limit=0`, `SYSTEM`.

Fixes the three MAX77705 charging issues while preserving all P1590 thermal, CPU, GPU, UFS, GNSS, and profiler guards:
1. **Corrected `CC_STATUS1` (`0x0B`) `VSAFE0V` bit 3 (`0x08`) polarity:** bit 3 = `1` means `VBUS > vSafe0V` (normal 5 V attached); genuine faults are `0x36` (`VCONNOCP | VCONNSC | AttachSrcErr | WATER`). Real Sink tuples (`71/08`, `B1/08`, `91/08`) are now decoded as valid Sink Rp rather than contradictory CC.
2. **Decoupled Sink-mode `PD19` (`HARDRESET_SENT`) / `PD16` from blocking WDT:** matches Samsung `max77705_pd.c` (Sink takes no VBUS action) and `max77705_charger.c` (independent WDT kick), preventing `state 11` watchdog starvation after ~80 s while still blocking Source/DFP roles, read errors, and real CC/water faults.
3. **Safe `900 mA` input lease (`CNFG_09 = 0x23`) with strict `<= 450 mA` charge (`CNFG_02`) and active AICL rollback:** allows verified Sink CC or dry BC1.2 CDP (`BC=0x82`) to engage an owned 900 mA input ceiling (stepping any inherited `CNFG_02 > 450 mA` down to `450 mA`), with 250 ms monitoring that immediately rolls `CNFG_09` back to `<= 475 mA` (`0x12`) on AICL sag (`!(INT_OK & 0x80)`), SoC `>= 67 C`, battery outside `10-39 C` / `3.0-4.35 V`, or any fault/detach.

After native build/flash, run optional passive observation when cool:
```powershell
powershell -ExecutionPolicy Bypass -File .\tools\s9-rev1591-auto.ps1 -Port COM125
```
Retain `serial.log`, `charger-protect.json`, `boot-xpc.json`, and `cpu-profile.json`. Previous `fix/s9-p1590-installer` / `s9/p15-2-70-locationd-work` branches remain untouched for rollback.
