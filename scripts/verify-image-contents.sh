#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:?Usage: verify-image-contents.sh /path/to/image x86|arm}"
ARCH="${2:?Usage: verify-image-contents.sh /path/to/image x86|arm}"
EXPECTED_HAP="83d12d417812b2c78acd7221327452017cfb2bddb9e95876e266068f0e7dbada"

if [[ "$ARCH" != "x86" && "$ARCH" != "arm" ]]; then
  printf 'Unsupported architecture: %s\n' "$ARCH" >&2
  exit 2
fi
if [[ "$(id -u)" -ne 0 ]]; then
  printf 'Run inside WSL as root so image partitions can be mounted read-only.\n' >&2
  exit 1
fi
if [[ ! -f "$IMAGE" ]]; then
  printf 'Missing image: %s\n' "$IMAGE" >&2
  exit 1
fi

IMAGE="$(realpath "$IMAGE")"
IMAGE_NAME="${IMAGE##*/}"
CHECKSUM_FILE="$(dirname "$IMAGE")/SHA256SUMS"
expected_image_hash=""
checksum_entries=0
if [[ -f "$CHECKSUM_FILE" ]]; then
  while read -r checksum name; do
    if [[ "$name" == "$IMAGE_NAME" ]]; then
      expected_image_hash="$checksum"
      checksum_entries=$((checksum_entries + 1))
    fi
  done < "$CHECKSUM_FILE"
fi
if [[ "$checksum_entries" -ne 1 || ! "$expected_image_hash" =~ ^[[:xdigit:]]{64}$ ]]; then
  printf 'Expected exactly one valid checksum entry for %s\n' "$IMAGE_NAME" >&2
  exit 1
fi
actual_image_hash="$(sha256sum "$IMAGE")"
actual_image_hash="${actual_image_hash%% *}"
if [[ "$actual_image_hash" != "$expected_image_hash" ]]; then
  printf 'Image checksum mismatch: %s\n' "$IMAGE_NAME" >&2
  exit 1
fi

work="$(mktemp -d)"
loop_device=""
mounted=0
hap_found=0
declare -A firmware_found=()
declare -A firmware_expected=()
if [[ "$ARCH" == "x86" ]]; then
  firmware_found[iwlwifi-7260-17.ucode]=0
  firmware_found[iwlwifi-7265-17.ucode]=0
  firmware_found[brcmfmac43241b4-sdio.bin]=0
  firmware_expected[iwlwifi-7260-17.ucode]="5d81a6003df0228a497ad27f916ba2c979614b4c439b0f45a5f2873dc0607fe8"
  firmware_expected[iwlwifi-7265-17.ucode]="91f699308f102a9ed90217d813bfdb355464ece958a4f8ac96bba5e9d77fe870"
  firmware_expected[brcmfmac43241b4-sdio.bin]="0e53e2eadb22610c298df18b631f571d216a3eca3d537812a6f074337fb38eca"
fi

cleanup() {
  local mountpoint
  for mountpoint in "$work"/part-*; do
    [[ -d "$mountpoint" ]] || continue
    if mountpoint -q "$mountpoint"; then
      umount "$mountpoint"
    fi
  done
  if [[ -n "$loop_device" ]]; then
    losetup -d "$loop_device"
  fi
  rm -rf "$work"
}
trap cleanup EXIT

loop_device="$(losetup --find --show --partscan "$IMAGE")"
mapfile -t partitions < <(lsblk -nrpo NAME,TYPE "$loop_device" | while read -r name type; do
  [[ "$type" == "part" ]] && printf '%s\n' "$name"
done)
for partition in "${partitions[@]}"; do
  filesystem="$(blkid -o value -s TYPE "$partition" 2>/dev/null || true)"
  [[ "$filesystem" == "ext4" ]] || continue
  mountpoint="$work/part-${partition##*-}"
  mkdir -p "$mountpoint"
  mount -o ro,noload "$partition" "$mountpoint"
  mounted=$((mounted + 1))
  while IFS= read -r -d '' file; do
    hash="$(sha256sum "$file")"
    hash="${hash%% *}"
    name="${file##*/}"
    if [[ "$name" == "Launcher.hap" && "$hash" == "$EXPECTED_HAP" ]]; then
      printf 'LAUNCHER_HAP_VERIFIED %s\n' "$file"
      hap_found=1
    fi
    if [[ "$ARCH" == "x86" && -n "${firmware_found[$name]+present}" && "$hash" == "${firmware_expected[$name]}" ]]; then
      printf 'AERO_FIRMWARE_VERIFIED %s %s\n' "$name" "$hash"
      firmware_found["$name"]=1
    fi
  done < <(find "$mountpoint" -xdev -type f \( -name 'Launcher.hap' -o -name 'iwlwifi-7260-17.ucode' -o -name 'iwlwifi-7265-17.ucode' -o -name 'brcmfmac43241b4-sdio.bin' \) -print0)
done

[[ "$mounted" -gt 0 ]] || {
  printf 'No ext4 partitions were mounted in %s\n' "$IMAGE_NAME" >&2
  exit 1
}
[[ "$hap_found" -eq 1 ]] || {
  printf 'Revolution III Launcher.hap with the expected hash was not found\n' >&2
  exit 1
}
if [[ "$ARCH" == "x86" ]]; then
  for name in "${!firmware_found[@]}"; do
    [[ "${firmware_found[$name]}" -eq 1 ]] || {
      printf 'Missing Aero firmware: %s\n' "$name" >&2
      exit 1
    }
  done
fi
printf 'IMAGE_CONTENTS_OK %s %s\n' "$ARCH" "$IMAGE_NAME"
