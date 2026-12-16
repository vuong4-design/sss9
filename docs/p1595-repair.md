# S9 P1595 / Rev15.2.75 — Storm Lock, MFC Idle Gate Fix & Conservative MIF DVFS

- Paired kernel branch: `s9/p15-2-75-storm-lock-mif-dvfs` (`tools/p1595-kernel.sha` = `e65dd55f8f9fbbbdbf3e00f524a5d5a2f588e2e9`)
- Paired installer branch: `fix/s9-p1595-installer`
- Boot-args budget: frozen at `280 / 280` bytes (`c68=1`, zero new boot-args)
- Host capture command: `powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\s9-rev1595-auto.ps1 -Port COM125`

## Highlights
1. **Package A1**: Eliminates `+3.66 C/s` `RAPID_RISE` at `boot ~340 s` by locking BIG M3 soft-parked (`598 MHz`) and LITTLE storm-capped (`715 MHz` at `>= 57 C`, `598 MHz` at `>= 62 C` inside `295–475 s`) whenever `fingers == 0 && !interactive`, immune to `PosterBoard`/`runningboardd` priority `31–37` `p1566` foreground classification.
2. **Package A2**: Keeps single-leaf `P545_MFC_QCH` (`0x302C`) only, checks QCH control bits `[1:0]`, adds `mfc_skip` bitmask telemetry, and retries cleanly on idle ticks.
3. **Option B1**: Initializes Samsung Exynos 9810 FVP constraint table on ACPM channel 1 (`DATA_INIT`/`SET_CONST` from validated ECT MINLOCK & FVMAP `<= 2093 MHz`) and steps `MIF` conservatively `1794 -> 1539 -> 1352 -> 1014 MHz` (`600 mV`) during static-screen idle with strict ECT MINLOCK ordering (`INT -> 534 MHz` before `MIF -> 1794 MHz`) and synchronous wake on DECON/Mali/MFC/UFS.
