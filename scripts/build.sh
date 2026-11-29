#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_ROOT="${WORK_ROOT:-$ROOT/.work}"
DIST_ROOT="${DIST_ROOT:-$ROOT/dist}"
REPO_BIN="$WORK_ROOT/bin/repo"
REPO_SHA="e5777ac7e8820c43773a0dcccab2cdf06ef8e81fa730cd100a152c86c5fb66e6"
REPO_URL="https://gitee.com/oschina/repo/raw/fork_flow/repo-py3"

usage() {
  printf 'Usage: %s {x86|arm|all}\n' "$0"
  printf 'Optional: X86_PRODUCT=adl|rkl JOBS=4 WORK_ROOT=... DIST_ROOT=...\n'
}

require_linux() {
  if [[ "$(uname -s)" != Linux ]]; then
    printf 'This build requires Linux or WSL2. Run it from the Ubuntu WSL shell.\n' >&2
    exit 1
  fi
}

for command in python3 git curl sha256sum; do
  if ! command -v "$command" >/dev/null 2>&1; then
    printf 'Missing required command: %s\n' "$command" >&2
    exit 1
  fi
done

ensure_repo() {
  mkdir -p "$WORK_ROOT/bin"
  if [[ -x "$REPO_BIN" ]] && printf '%s  %s\n' "$REPO_SHA" "$REPO_BIN" | sha256sum -c - >/dev/null 2>&1; then
    return
  fi
  curl -fL --retry 3 "$REPO_URL" -o "$REPO_BIN.tmp"
  printf '%s  %s\n' "$REPO_SHA" "$REPO_BIN.tmp" | sha256sum -c -
  chmod +x "$REPO_BIN.tmp"
  mv "$REPO_BIN.tmp" "$REPO_BIN"
}

sync_source() {
  local target="$1"
  local source="$WORK_ROOT/$target"
  local manifest revision manifest_args=()

  case "$target" in
    x86)
      manifest="https://gitee.com/openharmony_pc/manifests.git"
      revision="c0de71b8b17e5380ce96edeaed56cdc386fa910e"
      ;;
    arm)
      manifest="https://gitee.com/openharmony/manifest.git"
      revision="eb9ea591c81e41cefa3dc891038337d24edeb2c4"
      manifest_args=(-m chipsets/dayu200.xml)
      ;;
    *)
      printf 'Unknown target: %s\n' "$target" >&2
      exit 1
      ;;
  esac

  mkdir -p "$source"
  (
    cd "$source"
    if [[ ! -d .repo ]]; then
      "$REPO_BIN" init -u "$manifest" -b "$revision" --no-repo-verify "${manifest_args[@]}"
    fi
    "$REPO_BIN" sync -c -j"${JOBS:-4}" --no-tags --force-sync
    "$REPO_BIN" forall -c 'git lfs pull'
    bash build/prebuilts_download.sh
  )
}

build_x86() {
  local source="$WORK_ROOT/x86"
  local product="${X86_PRODUCT:-adl}"
  local images="$source/out/$product/packages/phone/images"

  if [[ "${X86_AERO:-0}" == "1" && "$product" != "adl" ]]; then
    printf 'Project Aero requires X86_PRODUCT=adl\n' >&2
    exit 1
  fi

  sync_source x86
  bash "$ROOT/scripts/apply-overlay.sh" "$source"
  bash "$ROOT/scripts/build-launcher-hap.sh"
  if [[ ! -f "$source/.duo-intel-bsp-applied" ]]; then
    local patch_log="$WORK_ROOT/intel-bsp-patch.log"
    (cd "$source" && \
      GIT_AUTHOR_NAME="Revolution III Build" GIT_AUTHOR_EMAIL="revolution3@localhost" \
      GIT_COMMITTER_NAME="Revolution III Build" GIT_COMMITTER_EMAIL="revolution3@localhost" \
      ./vendor/intel/common/apply_patch.sh) 2>&1 | tee "$patch_log"
    if grep -q 'failed to apply' "$patch_log"; then
      printf 'Intel BSP patch failed; see %s\n' "$patch_log" >&2
      exit 1
    fi
    touch "$source/.duo-intel-bsp-applied"
  fi
  bash "$ROOT/scripts/apply-x86-display-fix.sh" "$source"
  if [[ "${X86_AERO:-0}" == "1" ]]; then
    bash "$ROOT/scripts/apply-aero-overlay.sh" "$source" "$product"
  elif [[ -f "$source/.duo-aero-overlay.sha256" ]]; then
    bash "$ROOT/scripts/apply-aero-overlay.sh" "$source" adl --revert
  fi
  local build_args=(--product-name "$product" --compile-config enable_mesa3d --generate-ninja-trace=false)
  if [[ "${FAST_REBUILD:-0}" == "1" ]]; then
    build_args+=(--fast-rebuild)
  fi
  (cd "$source" && ./build.sh "${build_args[@]}")

  local loop_device
  loop_device="$(losetup -f)"
  if ! (cd "$source" && sudo bash vendor/intel/common/mk_disk.sh "$loop_device"); then
    sudo losetup -d "$loop_device"
    exit 1
  fi

  mkdir -p "$DIST_ROOT/x86_64"
  cp --sparse=always "$images/ohos_raw.img" "$DIST_ROOT/x86_64/revolution-iii-x86_64.img"
  (cd "$DIST_ROOT/x86_64" && sha256sum revolution-iii-x86_64.img > SHA256SUMS)
  printf 'x86_64 image: %s\n' "$DIST_ROOT/x86_64/revolution-iii-x86_64.img"
}

build_arm() {
  local source="$WORK_ROOT/arm"
  local images="$source/out/rk3568/packages/phone/images"

  sync_source arm
  bash "$ROOT/scripts/apply-overlay.sh" "$source"
  bash "$ROOT/scripts/build-launcher-hap.sh"
  local build_args=(--product-name rk3568 --generate-ninja-trace=false)
  if [[ "${FAST_REBUILD:-0}" == "1" ]]; then
    build_args+=(--fast-rebuild)
  fi
  (cd "$source" && ./build.sh "${build_args[@]}")

  mkdir -p "$DIST_ROOT/arm64"
  find "$images" -maxdepth 1 -type f -name '*.img' -exec cp --sparse=always {} "$DIST_ROOT/arm64/" \;
  (cd "$DIST_ROOT/arm64" && sha256sum ./*.img > SHA256SUMS)
  printf 'RK3568 images: %s\n' "$DIST_ROOT/arm64"
}

main() {
  require_linux
  ensure_repo
  case "${1:-}" in
    x86) build_x86 ;;
    arm) build_arm ;;
    all) build_x86; build_arm ;;
    *) usage; exit 2 ;;
  esac
}

main "$@"
