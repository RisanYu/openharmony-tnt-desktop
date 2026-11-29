#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_ROOT="${WORK_ROOT:-$ROOT/.work}"
PROJECT="$ROOT/desktop/phone-companion"
BUILD_DIR="$WORK_ROOT/revolution3-phone-companion"
SDK_ROOT="$WORK_ROOT/hvigor-sdk"
NODE_HOME="$WORK_ROOT/x86/prebuilts/build-tools/common/nodejs/node-v16.20.2-linux-x64"
OUTPUT_DIR="${DIST_ROOT:-$ROOT/dist}/phone"

if [[ ! -x "$NODE_HOME/bin/node" ]]; then
  printf 'OpenHarmony Node.js prebuilt not found: %s\n' "$NODE_HOME" >&2
  exit 1
fi
if [[ ! -d "$SDK_ROOT/11/ets" ]]; then
  printf 'API 11 SDK not found under: %s\n' "$SDK_ROOT" >&2
  exit 1
fi

mkdir -p "$BUILD_DIR" "$OUTPUT_DIR"
rsync -a --delete \
  --exclude build \
  --exclude .hvigor \
  --exclude node_modules \
  --exclude oh_modules \
  "$PROJECT/" "$BUILD_DIR/"

cd "$BUILD_DIR"
env -u DEVECO_SDK_HOME \
  OHOS_BASE_SDK_HOME="$SDK_ROOT" \
  NODE_HOME="$NODE_HOME" \
  PATH="$NODE_HOME/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
  bash ./hvigorw --no-daemon -p product=default assembleHap

HAP="$BUILD_DIR/phone_companion/build/default/outputs/default/phone_companion-default-unsigned.hap"
if [[ ! -f "$HAP" ]]; then
  HAP="$BUILD_DIR/phone_companion/build/default/outputs/default/phone_companion-default-signed.hap"
fi
if [[ ! -f "$HAP" ]]; then
  printf 'Phone companion HAP was not produced\n' >&2
  exit 1
fi
OUTPUT="$OUTPUT_DIR/PhoneCompanion.hap"
install -m 644 "$HAP" "$OUTPUT"
printf '%s  %s\n' "$(sha256sum "$OUTPUT" | cut -d' ' -f1)" "$OUTPUT"
