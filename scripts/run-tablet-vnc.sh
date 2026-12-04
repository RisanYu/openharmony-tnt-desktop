#!/usr/bin/env bash
# Revolution III LAN-VNC profile: same guest as run-x86-style boot, VNC on all interfaces.
# Intended for tablet thin-client use. No VNC password: trusted LAN only.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STATE_DIR="${STATE_DIR:-$ROOT/.work/qemu-x86}"
QEMU_BIN="${QEMU_BIN:-qemu-system-x86_64}"
KERNEL="${KERNEL:-${WORK_ROOT:-$ROOT/.work}/verify-x86/bzImage}"
INITRD="${INITRD:-${WORK_ROOT:-$ROOT/.work}/verify-x86/ramdisk.img}"
IMAGE="${IMAGE:-$ROOT/.work/stage16.raw}"
SHARE_IMG="${SHARE_IMG:-$STATE_DIR/hap-share.img}"
VNC="${VNC:-0.0.0.0:1}"

if ! command -v "$QEMU_BIN" >/dev/null 2>&1; then
  printf 'QEMU binary not found: %s\n' "$QEMU_BIN" >&2
  exit 1
fi
if [[ ! -f "$IMAGE" ]]; then
  printf 'Stage image not found: %s\n' "$IMAGE" >&2
  exit 1
fi

"$QEMU_BIN" \
  -accel "${ACCEL:-whpx}" -machine q35 -cpu max -smp "${CPUS:-4}" -m "${MEMORY:-10240}" \
  -kernel "$KERNEL" \
  -initrd "$INITRD" \
  -append "ignore_loglevel console=tty0,115200n8 console=ttyS0,115200n8 hardware=adl.linux ohos.boot.sn=1a2b3c4d enforcing=0 video=1920x1080 panic=30" \
  -drive file="$IMAGE",if=none,id=hd,format=raw \
  -device ich9-ahci,id=ahci \
  -device ide-hd,drive=hd,bus=ahci.0 \
  -drive file="$SHARE_IMG",if=none,id=share,format=raw \
  -device virtio-blk-pci,drive=share \
  -device virtio-vga,xres=1920,yres=1080 \
  -device virtio-keyboard \
  -usb \
  -device usb-tablet,id=tab0 \
  -device usb-mouse,id=mouse0 \
  -display none -vnc "$VNC" \
  -qmp tcp:127.0.0.1:4496,server,nowait \
  -serial tcp:127.0.0.1:4497,server,nowait \
  > "$STATE_DIR/s16-gtk.log" 2>&1 &
echo "qemu pid $!"