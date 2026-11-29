#!/bin/bash
set -eux
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export HOME=/root
PROJECT=/home/duo/smartisan-duo
WORK_ROOT="$PROJECT/.work"
DIST_ROOT="$PROJECT/dist"
SOURCE_DIR="$WORK_ROOT/arm/out/rk3568/packages/phone/images"
ARM_DIR="$DIST_ROOT/arm64"
STAGE_DIR="$DIST_ROOT/arm64-update-staging"

mkdir -p "$ARM_DIR"
find "$SOURCE_DIR" -maxdepth 1 -type f \
  \( -name '*.img' -o -name 'config.cfg' -o -name 'parameter.txt' -o -name 'MiniLoaderAll.bin' -o -name 'package-file' \) \
  -exec cp --sparse=always {} "$ARM_DIR/" \;
for name in config.cfg parameter.txt MiniLoaderAll.bin; do
  if [ ! -s "$ARM_DIR/$name" ]; then
    echo "ARM flash metadata missing: $name" >&2
    exit 1
  fi
done

loader_dir=""
for candidate in \
  "$WORK_ROOT/arm/device/board/hihope/rk3568/loader" \
  "$WORK_ROOT/arm/device/board/hihope/rk3568" \
  "$WORK_ROOT/arm/vendor/hihope/rk3568/loader" \
  "$WORK_ROOT/arm/vendor/hihope/rk3568"; do
  if [ -x "$candidate/afptool" ] && [ -x "$candidate/rkImageMaker" ] && [ -f "$candidate/package-file" ]; then
    loader_dir="$candidate"
    break
  fi
done
if [ -z "$loader_dir" ]; then
  echo 'Rockchip update.img packaging tools were not found' >&2
  exit 1
fi

rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR/Image" "$STAGE_DIR/loader"
find "$SOURCE_DIR" -maxdepth 1 -type f -name '*.img' -exec cp --sparse=always {} "$STAGE_DIR/Image/" \;
for name in misc.img bootctrl.img eng_chipset.img; do
  if [ ! -s "$STAGE_DIR/Image/$name" ] && [ -f "$loader_dir/$name" ]; then
    cp --sparse=always "$loader_dir/$name" "$STAGE_DIR/Image/$name"
  fi
done
cp --sparse=always "$SOURCE_DIR/MiniLoaderAll.bin" "$STAGE_DIR/Image/MiniLoaderAll.bin"
cp --sparse=always "$SOURCE_DIR/MiniLoaderAll.bin" "$STAGE_DIR/loader/MiniLoaderAll.bin"
cp --sparse=always "$SOURCE_DIR/parameter.txt" "$STAGE_DIR/Image/parameter.txt"
cp "$loader_dir/package-file" "$STAGE_DIR/package-file"
cp "$loader_dir/afptool" "$loader_dir/rkImageMaker" "$STAGE_DIR/"
chmod 755 "$STAGE_DIR/afptool" "$STAGE_DIR/rkImageMaker"
(
  cd "$STAGE_DIR"
  ./afptool -pack . update_tmp.img
  ./rkImageMaker -RK3568 Image/MiniLoaderAll.bin update_tmp.img update.img -os_type:androidos
)
magic="$(dd if="$STAGE_DIR/update.img" bs=4 count=1 status=none)"
if [ "$magic" != "RKFW" ]; then
  echo "Invalid Rockchip firmware magic: $magic" >&2
  exit 1
fi
cp --sparse=always "$STAGE_DIR/update.img" "$ARM_DIR/update.img"
rm -rf "$STAGE_DIR"
(
  cd "$ARM_DIR"
  find . -maxdepth 1 -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS
  sha256sum -c SHA256SUMS
)
find "$ARM_DIR" -maxdepth 1 -type f -printf '%f %s bytes\n' | sort
echo "ARM_FLASH_PACKAGE_READY"
timeout 1800s python3 -c 'from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler; import os; os.chdir("/home/duo/smartisan-duo/dist"); ThreadingHTTPServer(("0.0.0.0", 18080), SimpleHTTPRequestHandler).serve_forever()'
