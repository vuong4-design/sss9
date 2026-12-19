# P1596 Pride storage-format refusal witness

This is the P1596 joint installer profile plus one **diagnostic-only** addition.
Use the joint installer/metal/SSH profile, including the same locked `c68=1` boot
arguments. No new arguments, probes, lookups on the device, capability changes,
shader dumps, retry, GPU/USB/MIF/PSCI/charger changes, or permission changes.
The hardware's reported capabilities and the original dispatch result remain as-is.

## Follow-on: typed-storage candidate

The typed-storage installer preserves this witness and its limits, but the
underlying change is no longer diagnostic-only. Read
`s9-p1596-pride-typed-storage.md` in this artifact. It explains the limited
slot-0 R16/R8 write route and the preflight scope. Observe failing **or**
successful Pride work. A missing refusal by itself is not success: check
submit, completion, and pixels separately. For v1 rows from this candidate,
`branch=5` denotes refusal of the matching real storage descriptor/view
rather than a lowering rejection. ABI fields absent from this later event
remain `-1`. For this source lock, the expected runtime on boot is
`metal2vulkan-720ef1ce9ae2-c22927fe6fb4edb4`. Keep that identity, the source
manifest, and the matching serial log together.

## PanVK build failures

The candidate's PanVK build reports a controlled phase and the original
exit code without printing shell commands or the environment. On a PanVK
failure, Actions also stages the small text-only artifact
s9-panvk-build-evidence, with status.json, any Meson/Ninja logs that exist
(including the nested Meson logs), and an inventory of missing files.
The logs are size-bounded and URLs/credential fields are omitted. The
same archive URL, pinned SHA-256, PanVK source/options, and runtime safety
guards are used. This diagnostic does not change the R16/R8 source patch.

## Capture

1. Check the Actions source lock and the runtime identifier printed on boot.
   Use only an appropriate installer and a checked off-device backup; the
   **format-userdata** variant erases USERDATA.
2. Keep a fresh PuTTY serial log from boot. Use the existing Host v2 collector and
   safety stops without modification. One normally monitored repetition that
   includes Pride's ordinary workload and its outcome is enough for the first
   diagnostic; don't try to keep running after a guard stops the session.
3. Return that boot's `serial.log` and the Host v2 summary/manifest/trace, plus a new
   matching `.ips` only if one actually appears. No dyld cache or Apple binaries.
   A quick Windows check:

   ```powershell
   Select-String -LiteralPath .\serial.log -Pattern 'p1596-pride-format:|ShaderStorageImageExtendedFormats|p1596-pride-resource:.*submit_return'
   ```

## Schema v1

- Emitted only for the exact `PridePosterExtension` process on `c68=1` with the
  existing serial hook and after the same synchronous compute dispatch returns
  false. Up to 12 observations per PID/process and one capped marker. A dispatch
  can hold four different in-order observations; nonzero `lost` means more were
  recorded than fit. No async pipeline worker/replay coverage is implied.
- PID and boot provenance are required for a join. `q`/`c` reuse the prior trace's
  queue/command IDs; `dispatch` is that command's 1-based encoding sequence.
  `pipeline` is the runtime's numeric object ID, never a raw pointer or a shader
  hash; only use within the object's/scoped process's lifetime. `pipeline=0` or
  `q=0`/`c=0` mean identity not available. `tid`/`up_us` locate the return to
  the frontend. `obs` is 1-based inside the dispatch batch.
- `branch=1` = typed storage slot lowering guard. `branch=2` = ulong storage
  lowering refusal (declared view, if known, vs candidate `Rg32ui`).
  `branch=3` = a SPIR-V image type required the extended capability in one
  attempt. `branch=4` = the profile check found the global feature missing.
  3 alone is not a refusal or a Metal-slot mapping. These observations need not
  all appear, and a failed dispatch never implies Vulkan submitted work.
- `stage=0` kernel, 1 vertex, 2 fragment, 3 object, 4 mesh. `slot` is the Metal
  argument index in that stage, not a Vulkan binding. `access` bits 1 read, 2
  write, 4 atomic come from the shader slot analysis, not Metal usage hints.
  `texel` 0 float, 1 signed, 2 unsigned, 3 ulong. `spv` is the numeric SPIR-V
  image format. `vk_view` is the selected lowering view, **not** proof a
  `VkImageView` was created; `alias=1` means the choice asked for an alias.
- `metal`/`metal_type`/`metal_usage`/`samples` describe the actual bound Metal
  texture for the same slot. `vk_base`/`vk_type`/`vk_usage`/`vk_flags` are the
  image-plan values when an image plan is available, not a physical-device
  query. `-1` means not observed for any signed field. This witness does not
  attempt to reconstruct actual tiling, view-creation parameters or pNext.
- A matching refusal with no witness row remains **unknown**. A selected view
  is not a device-level support check or a verified pixel readback.
