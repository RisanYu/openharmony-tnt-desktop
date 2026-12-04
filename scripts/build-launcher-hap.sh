#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_ROOT="${WORK_ROOT:-$ROOT/.work}"
PROJECT="${PROJECT:-$ROOT/desktop/standalone-launcher}"
BUILD_DIR="$WORK_ROOT/revolution3-launcher"
LOG_DIR="$WORK_ROOT/../logs"
SDK_ROOT="$WORK_ROOT/hvigor-sdk"
NODE_HOME="$WORK_ROOT/x86/prebuilts/build-tools/common/nodejs/node-v16.20.2-linux-x64"
HAP="$BUILD_DIR/pad_launcher/build/default/outputs/default/pad_launcher-default-signed.hap"

for target in x86 arm; do
  launcher="$WORK_ROOT/$target/applications/standard/hap/Launcher.hap"
  mkdir -p "$(dirname "$launcher")"
  printf 'Installing Revolution III launcher HAP: %s\n' "$launcher"
done

if [[ ! -x "$NODE_HOME/bin/node" ]]; then
  printf 'OpenHarmony Node.js prebuilt not found: %s\n' "$NODE_HOME" >&2
  exit 1
fi
if [[ ! -d "$SDK_ROOT/11/ets" ]]; then
  printf 'API 11 SDK not found under: %s\n' "$SDK_ROOT" >&2
  exit 1
fi

if [[ ! -d "$PROJECT/signature" ]]; then
  for official in "$WORK_ROOT/x86/applications/standard/launcher/signature" \
                  "$WORK_ROOT/arm/applications/standard/launcher/signature"; do
    if [[ -d "$official" ]]; then
      mkdir -p "$PROJECT/signature"
      cp -a "$official/." "$PROJECT/signature/"
      break
    fi
  done
fi
if [[ ! -d "$PROJECT/signature" ]]; then
  printf 'Launcher signing material not found. Sync an OpenHarmony source tree first.\n' >&2
  exit 1
fi

mkdir -p "$BUILD_DIR" "$LOG_DIR"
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
  bash ./hvigorw --no-daemon \
  -p product=default \
  --mode module \
  -p module=pad_launcher@default \
  assembleHap

for target in x86 arm; do
  launcher="$WORK_ROOT/$target/applications/standard/hap/Launcher.hap"
  install -m 644 "$HAP" "$launcher"
  printf '%s  %s\n' "$(sha256sum "$launcher" | cut -d' ' -f1)" "$launcher"
done
