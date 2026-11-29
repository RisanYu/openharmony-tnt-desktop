#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != Linux ]]; then
  printf 'Run setup-env.sh inside Ubuntu WSL, not in Windows.\n' >&2
  exit 1
fi

if [[ "$(id -u)" -eq 0 ]]; then
  printf 'Run this script as your normal WSL user, not root.\n' >&2
  exit 1
fi

sudo apt-get update
sudo apt-get install -y \
  binutils bison flex git git-lfs gperf make patch perl pkg-config \
  python3 python3-dev python3-pip python3-mako python-is-python3 qemu-user rsync tar texinfo unzip zip \
  libatomic1 libc6-dev libcap-dev libglib2.0-dev libgmp-dev libmpc-dev \
  libncurses5-dev libpixman-1-dev libstdc++-11-dev zlib1g-dev lib32z1-dev \
  libssl-dev libxml2-utils xsltproc dosfstools mtools fdisk parted \
  e2fsprogs f2fs-tools grub-efi-amd64-bin nasm cmake ninja-build \
  device-tree-compiler u-boot-tools curl ca-certificates meson

printf 'fs.inotify.max_user_watches=524288\n' | sudo tee /etc/sysctl.d/99-openharmony.conf >/dev/null
sudo sysctl --system >/dev/null

printf 'Build dependencies installed. Next: bash scripts/build.sh x86\n'
