#!/bin/bash
set -ex
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export HOME=/root
PROJECT=/home/duo/smartisan-duo
WORK_ROOT="$PROJECT/.work"
DIST_ROOT="$PROJECT/dist"
mkdir -p /dev/fd
ln -sf /proc/self/fd /dev/fd
exec > /dev/console 2>&1
mount -t proc proc /proc || true
mount -t sysfs sysfs /sys || true
mount -t devtmpfs devtmpfs /dev || true
mkdir -p /dev/pts
mount -t devpts devpts /dev/pts || true
hostname revolution3-package
free -m
if ! awk '$2 == "/" && $4 ~ /(^|,)rw(,|$)/ { found=1 } END { exit !found }' /proc/mounts; then
  printf 'Root filesystem is not mounted read-write\n' >&2
  exit 1
fi
printf 'PREBUILD_FSCK_STATUS=UNSUPPORTED_BY_GUEST\n'
mkdir -p "$DIST_ROOT/x86_64" "$DIST_ROOT/arm64" "$DIST_ROOT/ovmf"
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
picker_declaration="$WORK_ROOT/hvigor-sdk/11/ets/api/@ohos.file.picker.d.ts"
if [ -f "$picker_declaration" ]; then
  grep -n -A80 -B10 'DocumentViewPicker' "$picker_declaration" || true
fi
PAYLOAD_ROOT=/tmp/revolution-payload
project_entry="$PROJECT/desktop/standalone-launcher/pad_launcher/src/main/ets/pages/EntryView.ets"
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
  tests/wireless_protocol_test.mjs \
  tests/phone_link_service_test.mjs \
  tests/cross_device_service_test.mjs \
  tests/check_project.py \
  scripts/aero_overlay.py \
  scripts/apply-aero-overlay.sh \
  scripts/recovery/patch-chipset-sdk.py \
  desktop/x86-overlay/aero/BUILD.gn \
  desktop/x86-overlay/firmware/SHA256SUMS \
  desktop/x86-overlay/firmware/wifi/iwlwifi-7260-17.ucode \
  desktop/x86-overlay/firmware/wifi/iwlwifi-7265-17.ucode \
  desktop/x86-overlay/firmware/brcm/brcmfmac43241b4-sdio.bin \
  desktop/x86-overlay/firmware/licenses/Intel-IWLWIFI.copyright \
  desktop/x86-overlay/firmware/licenses/Broadcom-BCM43XX.copyright; do
  mkdir -p "$(dirname "$PROJECT/$relative")"
  cp "$PAYLOAD_ROOT/$relative" "$PROJECT/$relative"
done
grep -q "unclearable: mission.unclearable === true" "$project_entry"
if grep -q "private openSystemTasks" "$project_entry"; then
  echo 'Launcher source is stale' >&2
  exit 1
fi
(cd "$PROJECT" && WORK_ROOT="$WORK_ROOT" DIST_ROOT="$DIST_ROOT" bash scripts/build-launcher-hap.sh) || exit 1
echo "LAUNCHER_HAP_READY"
(cd "$PROJECT" && WORK_ROOT="$WORK_ROOT" DIST_ROOT="$DIST_ROOT" bash scripts/build-phone-companion.sh) || exit 1
echo "PHONE_COMPANION_HAP_READY"
python3 - "$WORK_ROOT/x86/third_party/e2fsprogs/BUILD.gn" "$WORK_ROOT/arm/third_party/e2fsprogs/BUILD.gn" <<'PY'
from pathlib import Path
import sys

needle = '    "e2fsprogs/contrib/android/perms.c",\n'
source = '    "e2fsprogs/contrib/android/dac_config.cpp",\n'
for value in sys.argv[1:]:
    path = Path(value)
    text = path.read_text(encoding="utf-8")
    if source not in text:
        if text.count(needle) != 1:
            raise SystemExit(f"Unable to patch e2fsdroid sources in {path}")
        text = text.replace(needle, needle + source, 1)
        path.write_text(text, encoding="utf-8")
    print(f"E2FSDROID_DAC_READY {path}")
PY
python3 - "$WORK_ROOT/x86" "$WORK_ROOT/arm" <<'PY'
from pathlib import Path
import re
import sys

anchor = "    loadWorker(projectConfig, workerFile);\n"
marker = "    const duplicateEntryOutputs = new Map();\n"
patch = anchor + marker + """    for (const [entryName, entryValue] of Object.entries(projectConfig.entryObj)) {
      let outputName = entryName.split(String.fromCharCode(92)).join('/').split('?')[0];
      while (outputName.startsWith('./')) {
        outputName = outputName.slice(2);
      }
      outputName = outputName.toLowerCase();
      const sourcePath = path.resolve(entryValue.split('?')[0]);
      const previousSource = duplicateEntryOutputs.get(outputName);
      if (previousSource) {
        if (previousSource !== sourcePath) {
          throw new Error(`Conflicting entry output: ${outputName}`);
        }
        delete projectConfig.entryObj[entryName];
      } else {
        duplicateEntryOutputs.set(outputName, sourcePath);
      }
    }
    config.entry = projectConfig.entryObj;
    config.plugins.push({
      apply(compiler) {
        const traceWorkerAssets = (stage, compilation) => {
          const workerAssets = compilation.getAssets()
            .filter(asset => asset.name.includes('workers/'))
            .map(asset => ({ name: asset.name, info: asset.info }));
          console.error(`REVOLUTION_WORKER_ASSETS ${stage} ${JSON.stringify(workerAssets)}`);
        };
        compiler.hooks.compilation.tap('RevolutionWorkerCollisionTrace', (compilation) => {
          compilation.hooks.afterProcessAssets.tap({
            name: 'RevolutionWorkerCollisionTrace',
            stage: Infinity
          }, () => {
            traceWorkerAssets('afterProcessAssets', compilation);
            const outputs = new Map();
            for (const asset of compilation.getAssets()) {
              let outputName = asset.name.split(String.fromCharCode(92)).join('/').split('?')[0];
              while (outputName.startsWith('./')) {
                outputName = outputName.slice(2);
              }
              outputName = outputName.toLowerCase();
              if (!outputs.has(outputName)) {
                outputs.set(outputName, []);
              }
              outputs.get(outputName).push(asset.name);
            }
            for (const [outputName, names] of outputs) {
              if (names.length < 2) {
                continue;
              }
              const assets = names.map(name => compilation.getAsset(name));
              const compiled = assets.find(asset => asset.info.copied !== true);
              if (!compiled) {
                throw new Error(`Conflicting emitted assets: ${outputName}`);
              }
              for (const asset of assets) {
                if (asset.name !== compiled.name) {
                  compilation.deleteAsset(asset.name);
                  console.error(`REVOLUTION_REMOVED_COPY ${asset.name}`);
                }
              }
            }
            console.error(`REVOLUTION_ENTRIES ${JSON.stringify(config.entry)}`);
          });
        });
        compiler.hooks.emit.tap({
          name: 'RevolutionWorkerBeforeEmit',
          stage: -Infinity
        }, compilation => traceWorkerAssets('beforeEmit', compilation));
        compiler.hooks.emit.tap({
          name: 'RevolutionWorkerAfterEmit',
          stage: Infinity
        }, compilation => traceWorkerAssets('afterEmit', compilation));
      }
    });
"""
for value in sys.argv[1:]:
    root = Path(value)
    product = "adl" if root.name == "x86" else "rk3568"
    candidates = [
        root / "developtools/ace_ets2bundle/compiler/webpack.config.js",
        root / f"out/{product}/obj/developtools/ace_ets2bundle/ets_loader_ark/webpack.config.js",
    ]
    patched = 0
    for path in candidates:
        if not path.is_file():
            continue
        text = path.read_text(encoding="utf-8")
        pattern = re.escape(anchor) + r".*?(?=    if \(env\.compilerType)"
        text, count = re.subn(pattern, lambda match: patch, text, count=1, flags=re.DOTALL)
        if count != 1:
            raise SystemExit(f"Unable to locate worker registration in {path}")
        path.write_text(text, encoding="utf-8")
        patched += 1
    if not patched:
        raise SystemExit(f"Unable to find Ark webpack configuration under {root}")
    print(f"SMARTPERF_WORKER_DEDUP_READY {root} ({patched} configs)")
PY
python3 "$PROJECT/scripts/recovery/patch-chipset-sdk.py" "$WORK_ROOT/x86"
echo "X86_CHIPSET_SDK_X264_READY"
(cd "$WORK_ROOT/x86" && ./build.sh --product-name adl --compile-config enable_mesa3d --fast-rebuild --generate-ninja-trace=false --build-target SmartPerf__js_assets --jobs 2)
echo "SMARTPERF_WORKER_OUTPUT_READY"
bash "$PROJECT/scripts/apply-aero-overlay.sh" "$WORK_ROOT/x86" adl
echo "PROJECT_AERO_READY"
(cd "$WORK_ROOT/x86" && ./build.sh --product-name adl --compile-config enable_mesa3d --generate-ninja-trace=false --jobs 2)
python3 - "$WORK_ROOT/x86" "$PROJECT" <<'PY'
from pathlib import Path
import sys

sys.path.insert(0, str(Path(sys.argv[2]) / "scripts"))
from aero_overlay import AERO_SYMBOLS

source = Path(sys.argv[1])
candidates = [
    source / "out/kernel/OBJ/linux-5.10/.config",
    source / "out/kernel/src_tmp/linux-5.10/.config",
]
configs = [path for path in candidates if path.is_file()]
if not configs:
    raise SystemExit("Resolved ADL kernel configuration was not generated")
for path in configs:
    lines = path.read_text(encoding="utf-8").splitlines()
    missing = [symbol for symbol in sorted(AERO_SYMBOLS) if f"CONFIG_{symbol}=y" not in lines]
    if missing:
        raise SystemExit(f"Resolved ADL kernel configuration is missing: {', '.join(missing)}")
    print(f"KERNEL_AERO_CONFIG_READY {path}")
PY
(cd "$WORK_ROOT/arm" && ./build.sh --product-name rk3568 --fast-rebuild --generate-ninja-trace=false --jobs 2)
echo "LAUNCHER_REBUILD_READY"
cd "$WORK_ROOT/x86"
loop_device="$(losetup -f)"
bash vendor/intel/common/mk_disk.sh "$loop_device"
cp --sparse=always out/adl/packages/phone/images/ohos_raw.img "$DIST_ROOT/x86_64/revolution-iii-x86_64.img"
(cd "$DIST_ROOT/x86_64" && sha256sum revolution-iii-x86_64.img > SHA256SUMS)
find "$WORK_ROOT/arm/out/rk3568/packages/phone/images" -maxdepth 1 -type f -name '*.img' -exec cp --sparse=always {} "$DIST_ROOT/arm64/" \;
for name in config.cfg parameter.txt MiniLoaderAll.bin package-file; do
  source_file="$WORK_ROOT/arm/out/rk3568/packages/phone/images/$name"
  if [ -f "$source_file" ]; then
    cp --sparse=always "$source_file" "$DIST_ROOT/arm64/$name"
  fi
done
for name in config.cfg parameter.txt MiniLoaderAll.bin; do
  if [ ! -s "$DIST_ROOT/arm64/$name" ]; then
    echo "ARM flash metadata missing: $name" >&2
    exit 1
  fi
done
if ! find "$DIST_ROOT/arm64" -maxdepth 1 -type f -name '*.img' -size +0c | grep -q .; then
  echo 'ARM image export failed' >&2
  exit 1
fi
(cd "$DIST_ROOT/arm64" && find . -maxdepth 1 -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS && sha256sum -c SHA256SUMS)
for firmware in /usr/share/OVMF/OVMF_CODE.fd /usr/share/ovmf/OVMF.fd; do
  if [ -r "$firmware" ]; then
    cp "$firmware" "$DIST_ROOT/ovmf/OVMF_CODE.fd"
    break
  fi
done
if [ ! -s "$DIST_ROOT/ovmf/OVMF_CODE.fd" ]; then
  echo 'OVMF firmware export failed' >&2
  exit 1
fi
(cd "$DIST_ROOT/x86_64" && sha256sum -c SHA256SUMS)
find "$DIST_ROOT" -maxdepth 2 -type f -printf '%p %s bytes\n'
echo "PACKAGE_READY"
timeout 900s python3 -m http.server 18080 --bind 0.0.0.0 --directory "$DIST_ROOT"
poweroff -f
