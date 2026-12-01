#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_ROOT="${1:?Usage: apply-x86-display-fix.sh /path/to/openharmony/source}"
DEVICE_PATCH="$ROOT/scripts/patches/device_soc_intel/0001-open-drm-device-node-and-guard-discovery.patch"
QEMU_PATCH="$ROOT/scripts/patches/device_qemu/0001-complete-boot-after-animation.patch"
PATCHES=(
  "$ROOT/scripts/patches/third_party_mesa3d/0001-support-virtio-and-software-egl.patch"
  "$ROOT/scripts/patches/third_party_mesa3d/0002-expose-bgra-visual-for-virtio.patch"
  "$ROOT/scripts/patches/graphic_graphic_2d/0001-guard-frame-rate-manager-cleanup.patch"
  "$ROOT/scripts/patches/graphic_graphic_2d/0002-continue-hgm-init-without-gpu.patch"
  "$ROOT/scripts/patches/graphic_graphic_2d/0003-guard-one-shot-timer-start.patch"
  "$ROOT/scripts/patches/graphic_graphic_2d/0004-fix-egl-context-readiness.patch"
  "$ROOT/scripts/patches/graphic_graphic_2d/0005-prefer-bgra-for-virtio-egl-and-physical-screen.patch"
  "$ROOT/scripts/patches/graphic_graphic_2d/0006-fix-physical-screen-composition-format.patch"
)

cd "$SOURCE_ROOT/device/soc/intel"
if git apply --check "$DEVICE_PATCH" 2>/dev/null; then
  git apply "$DEVICE_PATCH"
elif git apply --reverse --check "$DEVICE_PATCH" 2>/dev/null; then
  printf 'Revolution III x86 fix already applied: %s\n' "$(basename "$DEVICE_PATCH")"
else
  printf 'Unable to apply Revolution III x86 fix: %s\n' "$(basename "$DEVICE_PATCH")" >&2
  exit 1
fi

cd "$SOURCE_ROOT/device/qemu"
if git apply --check "$QEMU_PATCH" 2>/dev/null; then
  git apply "$QEMU_PATCH"
elif git apply --reverse --check "$QEMU_PATCH" 2>/dev/null; then
  printf 'Revolution III x86 fix already applied: %s\n' "$(basename "$QEMU_PATCH")"
else
  printf 'Unable to apply Revolution III x86 fix: %s\n' "$(basename "$QEMU_PATCH")" >&2
  exit 1
fi

cd "$SOURCE_ROOT"
for patch in "${PATCHES[@]}"; do
  if git apply --check "$patch" 2>/dev/null; then
    git apply "$patch"
  elif git apply --reverse --check "$patch" 2>/dev/null; then
    printf 'Revolution III x86 fix already applied: %s\n' "$(basename "$patch")"
  else
    printf 'Unable to apply Revolution III x86 fix: %s\n' "$(basename "$patch")" >&2
    exit 1
  fi
done

chmod +x "$SOURCE_ROOT/third_party/mesa3d/ohos/build_mesa3d.py"
