# S9 P1596 / Rev15.2.76 — Static-Screen MIF 676 MHz DVFS, High Residency, 598 MHz Storm Cap & MFC Idle Gate

- Paired kernel branch: `s9/p15-2-76-mif676-residency-storm598` (`tools/p1596-kernel.sha` = `fd3b4a8a52eb4cfd1f778a28ef1d8054d308f1d6`)
- Paired installer branch: `fix/s9-p1596-installer`
- Boot-args budget: frozen at `280 / 280` bytes (`c68=1`, zero new boot-args)
- Host capture command: `powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\s9-rev1596-auto.ps1 -Port COM125`

## Highlights
1. **Static-screen MIF 676 MHz DVFS (`581.25 mV`, `10.8 GB/s`)**: extends P1595's proven FVP channel-1 + channel-0 ladder (`37/37` clean transitions, `0` faults) down two validated FVMAP/ECT steps (`1794 -> 1539 -> 1352 -> 1014 -> 845 -> 676 MHz`) with strict ECT MINLOCK ordering and automatic rollback to `1794 MHz`.
2. **Restore `>75%` MIF/Bus static residency**: gates synchronous UFS bus wake at `bytes >= 262144` (`256 KiB`) so routine 5 s background flushes (`p12712-var-flush`) no longer spam `37` wakes, tracks `ufs_quiet_skips`, and halves static re-entry quiet windows (`4 -> 2`).
3. **598 MHz LITTLE storm cap (`>= 55 C`)**: eliminates the `+2.034 C/s` LITTLE `RAPID_RISE` at `boot ~341 s` by clamping LITTLE A55 to `598 MHz` (`637.5 mV`) during the non-interactive `295-475 s` PosterBoard window whenever `SoC >= 55 C`, while keeping BIG M3 soft-parked (`unpark_count = 0`).
4. **Unlock idle MFC single-leaf QCH gate (`mfc_gates > 0`)**: replaces the rigid 32-bit `P545_MFC_DBG != 4u` check (`mfc_skip = 32`) with P127545's 2-read stability check and exposes raw `mfc_dbg` in `kern.hakios.p1596_mif676_stats`.
