#!/bin/bash
set -x
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export HOME=/root
export WORK_ROOT=/home/duo/smartisan-duo/.work
export DIST_ROOT=/home/duo/smartisan-duo/dist
export PROJECT_DESKTOP=/home/duo/smartisan-duo
mkdir -p /dev/fd
ln -sf /proc/self/fd /dev/fd
exec > /dev/console 2>&1
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mkdir -p /dev/pts
mount -t devpts devpts /dev/pts
hostname revolution3-recovery
mkdir -p /dev/fd
ln -sf /proc/self/fd /dev/fd
mkdir -p "$WORK_ROOT/x86/out" "$WORK_ROOT/arm/out"
ip link set lo up
for candidate in /sys/class/net/*; do
  iface="${candidate##*/}"
  if [ "$iface" != "lo" ]; then
    ip link set "$iface" up 2>/dev/null || true
    udhcpc -i "$iface" -n -q -t 5 2>/dev/null || true
    if ! ip -4 addr show dev "$iface" | grep -q 'inet '; then
      ip addr add 10.0.2.15/24 dev "$iface" 2>/dev/null || true
      ip route add default via 10.0.2.3 2>/dev/null || true
      printf 'nameserver 10.0.2.3\n' > /etc/resolv.conf
    fi
    break
  fi
done
ip addr
if ! command -v meson >/dev/null 2>&1 || ! python3 -c 'import mako' >/dev/null 2>&1; then
  apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install -y meson python3-mako
fi
PAYLOAD_ROOT=/tmp/revolution-payload
project_entry="$PROJECT_DESKTOP/desktop/standalone-launcher/pad_launcher/src/main/ets/pages/EntryView.ets"
for relative in \
  desktop/standalone-launcher/pad_launcher/src/main/ets/pages/EntryView.ets \
  desktop/standalone-launcher/pad_launcher/src/main/ets/services/WorkspaceContextService.ts \
  desktop/standalone-launcher/pad_launcher/src/main/ets/services/CrossDeviceProtocol.ts \
  desktop/standalone-launcher/pad_launcher/src/main/ets/services/CrossDeviceService.ts \
  desktop/standalone-launcher/pad_launcher/src/main/ets/MainAbility/MainAbility.ts \
  desktop/phone-companion/AppScope/app.json5 \
  desktop/phone-companion/AppScope/resources/base/element/string.json \
  desktop/phone-companion/AppScope/resources/base/media/icon.png \
  desktop/phone-companion/build-profile.json5 \
  desktop/phone-companion/hvigorfile.js \
  desktop/phone-companion/hvigorw \
  desktop/phone-companion/hvigor/hvigor-config.json5 \
  desktop/phone-companion/hvigor/hvigor-wrapper.js \
  desktop/phone-companion/oh-package.json5 \
  desktop/phone-companion/phone_companion/oh-package.json5 \
  desktop/phone-companion/phone_companion/build-profile.json5 \
  desktop/phone-companion/phone_companion/hvigorfile.js \
  desktop/phone-companion/phone_companion/src/main/module.json5 \
  desktop/phone-companion/phone_companion/src/main/ets/entryability/EntryAbility.ets \
  desktop/phone-companion/phone_companion/src/main/ets/pages/Index.ets \
  desktop/phone-companion/phone_companion/src/main/ets/services/CrossDeviceProtocol.ts \
  desktop/phone-companion/phone_companion/src/main/ets/services/PhoneLinkService.ts \
  desktop/phone-companion/phone_companion/src/main/resources/base/element/string.json \
  desktop/phone-companion/phone_companion/src/main/resources/base/element/color.json \
  desktop/phone-companion/phone_companion/src/main/resources/base/media/icon.png \
  desktop/phone-companion/phone_companion/src/main/resources/base/profile/main_pages.json \
  scripts/build-phone-companion.sh \
  scripts/recovery/patch-chipset-sdk.py \
  tests/wireless_protocol_test.mjs \
  tests/phone_link_service_test.mjs \
  tests/cross_device_service_test.mjs; do
  mkdir -p "$(dirname "$PROJECT_DESKTOP/$relative")"
  cp "$PAYLOAD_ROOT/$relative" "$PROJECT_DESKTOP/$relative"
done
grep -q "unclearable: mission.unclearable === true" "$project_entry"
if grep -q "private openSystemTasks" "$project_entry"; then
  echo 'Launcher source is stale' >&2
  exit 1
fi
(cd "$PROJECT_DESKTOP" && WORK_ROOT="$WORK_ROOT" DIST_ROOT="$DIST_ROOT" bash scripts/build-launcher-hap.sh) || exit 1
echo "LAUNCHER_HAP_READY"
(cd "$PROJECT_DESKTOP" && WORK_ROOT="$WORK_ROOT" DIST_ROOT="$DIST_ROOT" bash scripts/build-phone-companion.sh) || exit 1
echo "PHONE_COMPANION_HAP_READY"
ls -la "$WORK_ROOT/x86/out/preloader/adl" 2>/dev/null || true
ls -la "$WORK_ROOT/arm/out/preloader/rk3568" 2>/dev/null || true
python3 "$PROJECT_DESKTOP/scripts/recovery/patch-chipset-sdk.py" "$WORK_ROOT/x86"
echo "X86_CHIPSET_SDK_X264_READY"
(cd "$WORK_ROOT/x86" && ./build.sh --product-name adl --compile-config enable_mesa3d --fast-rebuild --generate-ninja-trace=false)
X86_RESULT=$?
echo "X86_BUILD_RESULT=$X86_RESULT"
if [ "$X86_RESULT" -eq 0 ]; then
  (cd "$WORK_ROOT/arm" && ./build.sh --product-name rk3568 --generate-ninja-trace=false)
  echo "ARM_BUILD_RESULT=$?"
fi
poweroff -f
