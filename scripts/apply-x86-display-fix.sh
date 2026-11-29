#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_ROOT="${1:?Usage: apply-x86-display-fix.sh /path/to/openharmony/source}"
PATCHES=(
  "$ROOT/scripts/patches/device_soc_intel/0001-open-drm-device-node-and-guard-discovery.patch"
  "$ROOT/scripts/patches/graphic_graphic_2d/0001-guard-frame-rate-manager-cleanup.patch"
)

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
