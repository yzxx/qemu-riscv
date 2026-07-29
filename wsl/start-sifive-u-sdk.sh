#!/usr/bin/env bash

set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=wsl/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

network=user
while (( $# )); do
    case $1 in
        --network)
            [[ $# -ge 2 ]] || die '--network requires user or none.'
            network=$2
            shift 2
            ;;
        *) die "Usage: $0 [--network user|none]" ;;
    esac
done
[[ $network == user || $network == none ]] || die '--network must be user or none.'

require_ubuntu_2204_wsl2
require_command qemu-system-riscv64

firmware="$TOOLS_ROOT/opensbi/fw_dynamic.bin"
uboot="$TOOLS_ROOT/uboot-sifive-u/u-boot.elf"
fit="$TOOLS_ROOT/sifive-u-sdk/sifive-u.itb"
opensbi_dtb="$TOOLS_ROOT/sifive-u-sdk/sifive-u-opensbi.dtb"
[[ -f $firmware && -f $uboot && -f $fit && -f $opensbi_dtb ]] ||
    die "sifive_u SDK artifacts are missing. Run './wsl/setup-sifive-u-sdk.sh' first."

network_args=(-nic user)
[[ $network == none ]] && network_args=(-nic none)

printf 'Starting QEMU sifive_u -> OpenSBI -> U-Boot -> Linux -> BusyBox.\n'
printf 'MAC: Cadence GEM; PHY: QEMU-emulated Marvell PHY; backend: %s.\n' "$network"
printf 'Press Ctrl+A, release both keys, then X to exit QEMU.\n'
exec qemu-system-riscv64 \
    -machine sifive_u -smp 5 -m 8G \
    -bios "$firmware" -dtb "$opensbi_dtb" -kernel "$uboot" \
    -device "loader,file=$fit,addr=0x90000000,force-raw=on" \
    "${network_args[@]}" \
    -nographic
