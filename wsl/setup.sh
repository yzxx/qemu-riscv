#!/usr/bin/env bash

set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=wsl/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

require_ubuntu_2204_wsl2

packages=(
    bc
    bison
    build-essential
    ca-certificates
    cpio
    device-tree-compiler
    flex
    gcc-riscv64-linux-gnu
    gdb-multiarch
    git
    gzip
    libgnutls28-dev
    libelf-dev
    libncurses-dev
    libc6-dev-riscv64-cross
    libssl-dev
    openssl
    pkg-config
    python3
    python3-dev
    python3-pyelftools
    python3-setuptools
    qemu-system-misc
    shellcheck
    swig
)

printf 'Installing Ubuntu 22.04 RISC-V build and debug dependencies...\n'
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${packages[@]}"

required=(
    git
    make
    python3
    qemu-system-riscv64
    riscv64-linux-gnu-gcc
    riscv64-linux-gnu-objcopy
    gdb-multiarch
)
for command_name in "${required[@]}"; do
    require_command "$command_name"
done

ensure_directories
printf 'Ubuntu 22.04 WSL2 environment is ready.\n'
printf 'QEMU: %s\n' "$(qemu-system-riscv64 --version | head -n 1)"
printf 'GCC:  %s\n' "$(riscv64-linux-gnu-gcc --version | head -n 1)"
printf 'GDB:  %s\n' "$(gdb-multiarch --version | head -n 1)"
printf "Next: './wsl/setup-opensbi.sh'\n"
