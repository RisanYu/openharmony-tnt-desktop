#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_ROOT="${DIST_ROOT:-$ROOT/dist}"
TARGET="${1:-all}"

verify_directory() {
  local directory="$1"
  if [[ ! -d "$directory" ]]; then
    printf 'Missing image directory: %s\n' "$directory" >&2
    exit 1
  fi
  if [[ ! -f "$directory/SHA256SUMS" ]]; then
    printf 'Missing checksums: %s\n' "$directory/SHA256SUMS" >&2
    exit 1
  fi
  (cd "$directory" && sha256sum -c SHA256SUMS)
  local image checksum name
  local -A checksummed_images=()
  while read -r checksum name; do
    [[ "$checksum" =~ ^[[:xdigit:]]{64}$ && "$name" == *.img ]] || {
      printf 'Invalid checksum entry in %s: %s %s\n' "$directory" "$checksum" "$name" >&2
      exit 1
    }
    [[ -z "${checksummed_images[$name]+present}" ]] || {
      printf 'Duplicate checksum entry in %s: %s\n' "$directory" "$name" >&2
      exit 1
    }
    [[ -f "$directory/$name" ]] || {
      printf 'Checksum references a missing image: %s\n' "$directory" "$name" >&2
      exit 1
    }
    checksummed_images["$name"]=1
  done < "$directory/SHA256SUMS"
  [[ "${#checksummed_images[@]}" -gt 0 ]] || {
    printf 'No images listed in %s/SHA256SUMS\n' "$directory" >&2
    exit 1
  }
  while IFS= read -r -d '' image; do
    name="${image##*/}"
    [[ -n "${checksummed_images[$name]+present}" ]] || {
      printf 'Image has no checksum entry: %s\n' "$image" >&2
      exit 1
    }
    [[ "$(stat -c '%s' "$image")" -gt 1048576 ]] || {
      printf 'Image is too small: %s\n' "$image" >&2
      exit 1
    }
    printf '%s %s bytes\n' "$name" "$(stat -c '%s' "$image")"
  done < <(find "$directory" -maxdepth 1 -type f -name '*.img' -print0)
}

case "$TARGET" in
  x86)
    verify_directory "$DIST_ROOT/x86_64"
    IMAGE="$DIST_ROOT/x86_64/revolution-iii-x86_64.img"
    fdisk -l "$IMAGE"
    ;;
  arm)
    verify_directory "$DIST_ROOT/arm64"
    ;;
  all)
    verify_directory "$DIST_ROOT/x86_64"
    verify_directory "$DIST_ROOT/arm64"
    fdisk -l "$DIST_ROOT/x86_64/revolution-iii-x86_64.img"
    ;;
  *)
    printf 'Usage: %s {x86|arm|all}\n' "$0" >&2
    exit 2
    ;;
esac
