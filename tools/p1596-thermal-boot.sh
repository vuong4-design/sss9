#!/bin/bash
# Build only the starlte BOOT image. This uses the exact -U build's BOOT inputs,
# without invoking any installer, formatting, staging a SYSTEM ZIP or a device.
set -euo pipefail
[ "$#" = 4 ] || [ "$#" = 5 ] || { echo 'usage: p1596-thermal-boot.sh WORKDIR OUT.img EXTRA EXPECTED_BOOT_ARGS_LOG [KERNEL_SHA]' >&2; exit 2; }
W=$1 OUT=$2 EXTRA=$3 LOG=$4 WANT_KERNEL=${5:-112a2d2bd0f7dedd759113c4610f9530580ed973}
case "$OUT" in */scion-starlte-thermal-boot-only.img|*/scion-starlte-p1597-gpu-idle-boot-only.img|*/scion-starlte-p1598-poster-trace-2c-boot-only.img|*/scion-starlte-p1599-poster-prewarm-sleep-boot-only.img|*/scion-starlte-p1600-poster-freshness-boot-only.img|*/scion-starlte-p1601-home-idle-thermal-boot-only.img|*/scion-starlte-p1602-gnss-touch-idle-boot-only.img|*/scion-starlte-p1603-little-irq-psci-probe-boot-only.img|*/scion-starlte-p1604-psci-3b1-standby-boot-only.img) ;; *) echo 'unexpected BOOT output name' >&2; exit 2;; esac
[[ "$WANT_KERNEL" =~ ^[0-9a-f]{40}$ ]] || { echo 'malformed expected kernel SHA' >&2; exit 2; }
[ "$(git -C "$W/k" rev-parse HEAD)" = "$WANT_KERNEL" ]
[ "$(git -C "$W/pkg" rev-parse HEAD)" = 54ae71c61be964582d2b97b5f3e5cee9fee481a9 ]
[[ "$EXTRA" =~ ^([a-zA-Z0-9_]+=[a-zA-Z0-9_.-]+)(\ [a-zA-Z0-9_]+=[a-zA-Z0-9_.-]+)*$ ]]
read -r -a extras <<< "$EXTRA"
for arg in "${extras[@]}"; do
  case "$arg" in ufs_write=*|var_hfs=*|system_apfs=*|epoch=*|loader_return_after=*) echo 'unexpected storage/loader argument override' >&2; exit 2;; esac
done
# mkinstaller.sh at the locked packaging SHA prepends these exact three
# arguments for starlte when building the former -U zip; -U also built an
# unrelated format payload. Here storage boot args are NOT tied to formatting.
"$W/k/devices/starlte/mkimage.sh" -q -o "$OUT" -k "$W/kernels/kernel-starlte" \
  -r "$W/k/userland/root.apfs" -s 0 ufs_write=1 var_hfs=ufs_USERDATA_data system_apfs=ufs_SYSTEM \
  "${extras[@]}" | tee "$LOG"
test -s "$OUT"
