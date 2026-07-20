#!/usr/bin/env bash

set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

force=0
case ${1:-} in
    '') ;;
    --force) force=1 ;;
    *) die "Usage: $0 [--force]" ;;
esac

require_ubuntu_2204_wsl2
for command_name in git make python3 riscv64-linux-gnu-gcc bison flex bc swig pkg-config qemu-system-riscv64 gdb-multiarch; do
    require_command "$command_name"
done
ensure_directories

source_dir="$SOURCE_ROOT/u-boot-v2025.01"
build_dir="$BUILD_ROOT/u-boot-v2025.01"
uboot_dir="$TOOLS_ROOT/uboot"
uboot_elf="$uboot_dir/uboot.elf"
uboot_bin="$uboot_dir/u-boot.bin"
build_info="$uboot_dir/build-info.json"

if (( force )); then
    printf 'Forcing a clean U-Boot source checkout and rebuild...\n'
    safe_remove_tool_path "$source_dir"
    safe_remove_tool_path "$build_dir"
    safe_remove_tool_path "$uboot_dir"
elif [[ -f $uboot_elf && -f $uboot_bin && -f $build_info ]]; then
    metadata_commit=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["ubootCommit"])' "$build_info" 2>/dev/null || true)
    metadata_sha=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["elfSha256"])' "$build_info" 2>/dev/null || true)
    metadata_bin_sha=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["binarySha256"])' "$build_info" 2>/dev/null || true)
    if [[ $metadata_commit == "$UBOOT_COMMIT" &&
        $metadata_sha == "$(sha256_file "$uboot_elf")" &&
        $metadata_bin_sha == "$(sha256_file "$uboot_bin")" ]]; then
        printf 'U-Boot %s is already built from %s.\n' "$UBOOT_VERSION" "$UBOOT_COMMIT"
        printf 'ELF image: %s\n' "$uboot_elf"
        exit 0
    fi
fi

clone_pinned_source "$UBOOT_URL" "$UBOOT_VERSION" "$UBOOT_COMMIT" "$source_dir" U-Boot
mkdir -p "$build_dir" "$uboot_dir"

printf 'Configuring U-Boot %s for QEMU RISC-V 64-bit S-mode...\n' "$UBOOT_VERSION"
make -C "$source_dir" O="$build_dir" CROSS_COMPILE=riscv64-linux-gnu- qemu-riscv64_smode_defconfig
printf 'Building U-Boot %s from source...\n' "$UBOOT_VERSION"
make -C "$source_dir" O="$build_dir" CROSS_COMPILE=riscv64-linux-gnu- -j"$(cpu_jobs)"

[[ -f $build_dir/u-boot && -f $build_dir/u-boot.bin ]] ||
    die "U-Boot build completed without the expected images in $build_dir."
install -m 0644 "$build_dir/u-boot" "$uboot_elf"
install -m 0644 "$build_dir/u-boot.bin" "$uboot_bin"

write_build_info "$build_info" \
    "ubootVersion=$UBOOT_VERSION" \
    "ubootCommit=$(git -C "$source_dir" rev-parse HEAD)" \
    'defconfig=qemu-riscv64_smode_defconfig' \
    'target=riscv64-linux-gnu' \
    "ubuntu=$(source /etc/os-release; printf '%s' "$PRETTY_NAME")" \
    "compiler=$(riscv64-linux-gnu-gcc --version | head -n 1)" \
    "hostCompiler=$(gcc --version | head -n 1)" \
    "make=$(make --version | head -n 1)" \
    "qemu=$(qemu-system-riscv64 --version | head -n 1)" \
    "gdb=$(gdb-multiarch --version | head -n 1)" \
    "elfSha256=$(sha256_file "$uboot_elf")" \
    "binarySha256=$(sha256_file "$uboot_bin")"

printf 'U-Boot %s built successfully from source.\n' "$UBOOT_VERSION"
printf 'ELF image: %s\n' "$uboot_elf"
printf "Next: './wsl/test-uboot.sh'\n"
