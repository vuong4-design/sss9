# P1597 GPU auto-idle: BOOT only, reuse #26's SYSTEM and existing USERDATA

This build pairs kernel commit `3b5bf64bebcaafa5b6a61bb830491b20ff988afc` (`s9/p1597-gpu-idle`) with the
exact **diagnostics OFF + bundled SSH OFF** standalone BOOT-only profile from
`fix/s9-p1596-thermal-control-installer` (`2ed56f6`), reusing the already
installed **#26 SYSTEM** (`metal2vulkan-720ef1ce9ae2-c22927fe6fb4edb4`) and
existing warm `USERDATA`.

## Changes under `c68=1` (kernel Mali idle-gating only)
1. **MIF-aware paired adaptive grace/cooldown (`p1597_gpu_grace_next`)**: uses
   pure Mali G3D hardware wake latency (`g3d_lab_last_wake_us`, ~1.25–1.60 ms)
   while still guarding total bus+GPU wake latency (`<= 12 ms` fast, `> 15 ms`
   backoff to `15 s`) and short OFFs (`< 5 s` backoff to `15 s`), stepping
   paired `grace_ms`/`cooldown_ms` down `10 s -> 6 s -> 5 s` on long OFFs.
2. **Sustained guarded auto-lease (`p1597_gpu_plan` / `p1597_gpu_clean`)**:
   raises session budget from `600 s / 24 gates` to `3600 s / 256 gates` (up to
   24 clean rollover sessions / 24 h / 6144 gates) while keeping all thermal,
   display, 30 s cooldown, and permanent fault/mismatch/manual-stop latches.
3. No changes to `boot-args` (exact locked 280-byte `c68=1` profile), MIF/bus
   DVFS, thermal limits, charger, MFC, PSCI, or userland/Metal runtime.

## Flash & Verification Checklist
- Flash `scion-starlte-p1597-gpu-idle-boot-only.img` to **BOOT only** in TWRP.
  Do **not** flash SYSTEM/RECOVERY or wipe/format USERDATA.
- Collect serial from boot + standard read-only Host v2 capture (`trace4-A/B`).
- Confirm in `serial.log`:
  - `hakios_kver=...-g3b5bf64` and `runtime=c22927fe6fb4edb4`
  - `p1547-gpu-auto: session=1 seconds=3600 gates=256`
  - `p1542-gpu-job: ... next_grace=6000` (ticket 1) -> `next_grace=5000` (ticket 2+)
  - `p1596-gpu-shadow: ... grace_ms=5000 cooldown_ms=5000`
  - Zero `p1547-gpu-close` at `~686 s`, zero GPU/wake/MIF/bus faults, zero crashes
  - Compare `GPU OFF %`, `MIF 676 MHz %`, `[150-295 s]` / `[475-600 s]` / `[685-730 s]`
    temperatures directly against `trace3-hostv2-A` and `trace3-hostv2-B`.
