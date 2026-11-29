#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_ROOT="${DIST_ROOT:-$ROOT/dist}"
IMAGE="${1:-$DIST_ROOT/x86_64/revolution-iii-x86_64.img}"
STATE_DIR="${STATE_DIR:-${WORK_ROOT:-$ROOT/.work}/qemu-x86}"
QMP_SOCKET="$STATE_DIR/qmp.sock"
SERIAL_LOG="$STATE_DIR/serial.log"
MEMORY="${MEMORY:-4096}"
CPUS="${CPUS:-4}"

if [[ "$(uname -s)" != Linux ]]; then
  printf 'Run this script inside Ubuntu WSL.\n' >&2
  exit 1
fi
if [[ ! -f "$IMAGE" ]]; then
  printf 'Image not found: %s\nBuild it first with: bash scripts/build.sh x86\n' "$IMAGE" >&2
  exit 1
fi
for command in qemu-system-x86_64 qemu-img sha256sum flock; do
  if ! command -v "$command" >/dev/null 2>&1; then
    printf 'Missing required command: %s\n' "$command" >&2
    exit 1
  fi
done

IMAGE="$(realpath "$IMAGE")"
mkdir -p "$STATE_DIR"
exec 9>"$STATE_DIR/run.lock"
if ! flock -n 9; then
  printf 'Another QEMU instance is using %s\n' "$STATE_DIR" >&2
  exit 1
fi
IMAGE_DIR="$(dirname "$IMAGE")"
if [[ "${VERIFY_CHECKSUM:-1}" == "1" ]]; then
  if [[ ! -f "$IMAGE_DIR/SHA256SUMS" ]]; then
    printf 'Missing checksums: %s\n' "$IMAGE_DIR/SHA256SUMS" >&2
    exit 1
  fi
  expected_hash=""
  checksum_entries=0
  image_name="${IMAGE##*/}"
  while read -r checksum name; do
    if [[ "$name" == "$image_name" ]]; then
      expected_hash="$checksum"
      checksum_entries=$((checksum_entries + 1))
    fi
  done < "$IMAGE_DIR/SHA256SUMS"
  if [[ "$checksum_entries" -ne 1 || ! "$expected_hash" =~ ^[[:xdigit:]]{64}$ ]]; then
    printf 'Expected exactly one valid checksum entry for %s\n' "$IMAGE" >&2
    exit 1
  fi
  actual_hash="$(sha256sum "$IMAGE")"
  actual_hash="${actual_hash%% *}"
  if [[ "$actual_hash" != "$expected_hash" ]]; then
    printf 'Image checksum mismatch: %s\n' "$IMAGE" >&2
    exit 1
  fi
fi

OVMF="${OVMF:-/usr/share/OVMF/OVMF_CODE.fd}"
if [[ ! -r "$OVMF" ]]; then
  OVMF="/usr/share/ovmf/OVMF.fd"
fi
if [[ ! -r "$OVMF" ]]; then
  printf 'OVMF firmware not found. Install it with: sudo apt-get install ovmf\n' >&2
  exit 1
fi

DRIVE_FILE="$IMAGE"
DRIVE_FORMAT="raw"
DRIVE_OPTIONS="snapshot=on"
if [[ "${PERSIST:-0}" == "1" ]]; then
  OVERLAY="$STATE_DIR/revolution-iii-overlay.qcow2"
  IMAGE_HASH="$(sha256sum "$IMAGE" | cut -d' ' -f1)"
  if [[ -f "$OVERLAY" ]]; then
    SAVED_HASH="$(cat "$STATE_DIR/backing-image.sha256" 2>/dev/null || true)"
    if [[ "$SAVED_HASH" != "$IMAGE_HASH" ]]; then
      printf 'The base image changed. Use a new STATE_DIR or remove the old test overlay.\n' >&2
      exit 1
    fi
  else
    qemu-img create -f qcow2 -F raw -b "$IMAGE" "$OVERLAY"
    printf '%s\n' "$IMAGE_HASH" > "$STATE_DIR/backing-image.sha256"
  fi
  DRIVE_FILE="$OVERLAY"
  DRIVE_FORMAT="qcow2"
  DRIVE_OPTIONS=""
fi

if [[ -r /dev/kvm ]]; then
  CPU="${CPU:-host}"
else
  CPU="${CPU:-max}"
fi
rm -f "$QMP_SOCKET"
QEMU_ARGS=(
  -machine "q35,accel=kvm:tcg"
  -cpu "$CPU"
  -m "$MEMORY"
  -smp "$CPUS"
  -rtc base=localtime
  -bios "$OVMF"
  -drive "file=$DRIVE_FILE,format=$DRIVE_FORMAT,if=virtio${DRIVE_OPTIONS:+,$DRIVE_OPTIONS}"
  -device virtio-vga
  -netdev user,id=net0
  -device virtio-net-pci,netdev=net0
  -device qemu-xhci
  -device usb-kbd
  -device usb-tablet
  -qmp "unix:$QMP_SOCKET,server=on,wait=off"
  -serial "file:$SERIAL_LOG"
  -monitor none
)
if [[ "${HEADLESS:-0}" == "1" ]]; then
  QEMU_ARGS+=(-display none)
else
  QEMU_ARGS+=(-display "${DISPLAY_BACKEND:-gtk,gl=off}")
fi

printf 'Booting %s\n' "$IMAGE"
printf 'Serial log: %s\nQMP socket: %s\n' "$SERIAL_LOG" "$QMP_SOCKET"
exec qemu-system-x86_64 "${QEMU_ARGS[@]}"
