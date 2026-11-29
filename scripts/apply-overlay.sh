#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_ROOT="${1:?Usage: apply-overlay.sh /path/to/openharmony/source}"
OVERLAY="$ROOT/desktop/launcher-overlay"
LAUNCHER="$SOURCE_ROOT/applications/standard/launcher"
ENTRY="$LAUNCHER/product/pad/src/main/ets/pages/EntryView.ets"

if [[ ! -f "$ENTRY" ]]; then
  printf 'OpenHarmony launcher not found: %s\n' "$ENTRY" >&2
  exit 1
fi

cp "$OVERLAY/product/pad/src/main/ets/pages/EntryView.ets" "$ENTRY"

RAW_FILE_DIR="$LAUNCHER/product/pad/src/main/resources/rawfile"
mkdir -p "$RAW_FILE_DIR"
cp "$OVERLAY/product/pad/src/main/resources/rawfile/tnt-desktop-wallpaper.jpg" "$RAW_FILE_DIR/"
cp "$OVERLAY/product/pad/src/main/resources/rawfile/smartisan-mark.png" "$RAW_FILE_DIR/"

if [[ -f "$SOURCE_ROOT/vendor/intel/common/mk_disk.sh" ]]; then
  python3 - "$SOURCE_ROOT/vendor/intel/common/mk_disk.sh" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
text = text.replace(
    "cp $IMAGE_DIR/vmlinuz-6.6.22 $BOOT_TMP/boot/bzImage",
    "kernel=\"$(find \"$IMAGE_DIR\" -maxdepth 1 -type f -name 'vmlinuz-*' | sort | tail -n 1)\"\n"
    "if [ -z \"$kernel\" ]; then\n"
    "  echo \"No vmlinuz image found in $IMAGE_DIR\" >&2\n"
    "  exit 1\n"
    "fi\n"
    "cp \"$kernel\" $BOOT_TMP/boot/bzImage",
)
path.write_text(text, encoding="utf-8")
PY
fi

if [[ -f "$SOURCE_ROOT/third_party/x264/BUILD.gn" && -f "$SOURCE_ROOT/third_party/x264/x264.h" ]]; then
  python3 - "$SOURCE_ROOT/third_party/x264" <<'PY'
from pathlib import Path
import re
import sys

root = Path(sys.argv[1])
header = (root / "x264.h").read_text(encoding="utf-8")
match = re.search(r"^#define\s+X264_BUILD\s+(\d+)\s*$", header, re.MULTILINE)
if not match:
    raise SystemExit("Unable to determine x264 ABI version")
path = root / "BUILD.gn"
text = path.read_text(encoding="utf-8")
updated, count = re.subn(
    r'libx264_shared_name\s*=\s*"libx264\.so\.\d+"',
    f'libx264_shared_name = "libx264.so.{match.group(1)}"',
    text,
)
if count != 1:
    raise SystemExit("Unable to patch x264 ABI version in BUILD.gn")
path.write_text(updated, encoding="utf-8")
PY
fi

if [[ -f "$SOURCE_ROOT/third_party/e2fsprogs/BUILD.gn" ]]; then
  python3 - "$SOURCE_ROOT/third_party/e2fsprogs/BUILD.gn" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
needle = '    "e2fsprogs/contrib/android/perms.c",\n'
source = '    "e2fsprogs/contrib/android/dac_config.cpp",\n'
if source not in text:
    if text.count(needle) != 1:
        raise SystemExit("Unable to patch e2fsdroid DAC source")
    text = text.replace(needle, needle + source, 1)
    path.write_text(text, encoding="utf-8")
PY
fi

if [[ -f "$SOURCE_ROOT/developtools/ace_ets2bundle/compiler/webpack.config.js" ]]; then
  python3 - "$SOURCE_ROOT/developtools/ace_ets2bundle/compiler/webpack.config.js" <<'PY'
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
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
        compiler.hooks.compilation.tap('RevolutionAssetCollisionGuard', (compilation) => {
          compilation.hooks.afterProcessAssets.tap({
            name: 'RevolutionAssetCollisionGuard',
            stage: Infinity
          }, () => {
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
          });
        });
      }
    });
"""
text = path.read_text(encoding="utf-8")
pattern = re.escape(anchor) + r".*?(?=    if \(env\.compilerType)"
text, count = re.subn(pattern, lambda match: patch, text, count=1, flags=re.DOTALL)
if count != 1:
    raise SystemExit("Unable to locate worker registration in Ark webpack config")
path.write_text(text, encoding="utf-8")
PY
fi

if [[ -f "$SOURCE_ROOT/build/prebuilts_download.py" ]]; then
  python3 - "$SOURCE_ROOT/build/prebuilts_download.py" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
text = text.replace(
    "from urllib.request import urlopen",
    "from urllib.request import Request, urlopen",
)
text = text.replace(
    "response = urlopen(url)",
    'response = urlopen(Request(url, headers={"User-Agent": "Mozilla/5.0"}))',
)
path.write_text(text, encoding="utf-8")
PY
fi

printf 'Revolution III launcher applied to %s\n' "$LAUNCHER"
