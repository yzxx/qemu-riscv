#!/usr/bin/env bash

set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=wsl/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

harts=1
memory=256
while (( $# )); do
    case $1 in
        --harts) [[ $# -ge 2 ]] || die '--harts requires a value.'; harts=$2; shift 2 ;;
        --memory) [[ $# -ge 2 ]] || die '--memory requires a value in MiB.'; memory=$2; shift 2 ;;
        *) die "Usage: $0 [--harts N] [--memory MiB]" ;;
    esac
done

require_ubuntu_2204_wsl2
require_command qemu-system-riscv64
validate_uint harts "$harts" 1 256
validate_uint memory "$memory" 16 1048576

firmware="$TOOLS_ROOT/opensbi/fw_dynamic.bin"
uboot="$TOOLS_ROOT/uboot/uboot.elf"
[[ -f $firmware ]] || die "OpenSBI firmware is missing. Run './wsl/setup-opensbi.sh' first."
[[ -f $uboot ]] || die "U-Boot is missing. Run './wsl/setup-uboot.sh' first."

printf 'Starting OpenSBI -> U-Boot. Press Ctrl+A, release, then X to exit QEMU.\n'
exec qemu-system-riscv64 \
    -machine virt -cpu rv64 -smp "$harts" -m "${memory}M" \
    -bios "$firmware" -kernel "$uboot" \
    -nographic
