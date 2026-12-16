# S9 P1593 / Rev15.2.73 — Hardware Idle Power Gate & Daemon Storm Clamp

## Paired Branches & Source Lock
- Installer branch (`vuong4-design/sss9`): `fix/s9-p1593-installer` (package `15.2.73`)
- Kernel branch (`vuong4-design/s-kernel`): `s9/p15-2-73-idle-power-gate` (`b9976e0162b1c6f739b2a4c8c4076f2c79c6637c`)
- Boot-args: unchanged (`280 / 280` bytes, `c68=1`)

## Summary of Changes
1. **Isolated-frame filter (`<= 50 ms` moving-frame rule)**: Stops isolated static redraws (`> 50 ms`, e.g. clock ticks) from resetting BIG M3 quiet time or unparking BIG M3 (`static_frames_ignored`).
2. **Foreground-aware BIG M3 soft-park & daemon storm clamp**: Keeps BIG M3 soft-parked (`recommended_cores = 0x87`) during non-interactive background bursts (`PosterBoard` / `*PosterExtension`, `dasd`) when foreground load `<= 25%`, with bounded frequency caps (`858/650 MHz` BIG, `1248/1053 MHz` LITTLE) and instant unpark on touch, moving frames, or foreground load `>= 40%`.
3. **Wi-Fi / PCIe UI-OFF clock gate + awake poll backoff + auto `PM_FAST`**: Gates `ELBI_QCH_SEL` (`0xfff`) + `GATE_SYSMMU` auto-QCH and suspends `500 Hz` BAR0 MMIO polling (`64 ms` sleep) when Wi-Fi is OFF in UI; backs off awake empty polls (`2 -> 4 -> 8 -> 16 ms`) and enables `PM_FAST` (`200 ms`) on join when `p148_wifi_pm == 0`.
4. **Bluetooth UI-OFF hardware sleep + event wait**: Drives `BT_WAKE` LOW, clears `GATE_MANUAL` on `UART_BT` gates for CMU auto-QCH, and blocks `200 ms` on `p1593_bt_event` when Bluetooth has no open client, restoring clocks + `BT_WAKE` HIGH + `5 ms` settle synchronously before any UART use.
5. **ABOX silent pause & clock release**: Stops `RDMA0` + `UAIF1` and releases `ABOX_QCHANNEL_DISABLE` + `ABOX_SYSPOWER_CTRL` after sustained silence across screen-ON and screen-OFF, waking immediately on audio write/activity.
6. **`SSP_MAG` passive GNSS reader fix**: Allows `200 ms` (`5 Hz`) screen-ON idle magnetometer throttle when `/dev/hakios-gnss` is passively open (`16u`) without an active/pending GNSS hub RPC (`32u`).
7. **Host verification**: `tools/s9-rev1593-auto.ps1` verifies `kern.hakios.p1593_revision=1593` and captures `kern.hakios.p1593_power_stats`.
