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
for command_name in git make python3 riscv64-linux-gnu-gcc riscv64-linux-gnu-objcopy qemu-system-riscv64 gdb-multiarch; do
    require_command "$command_name"
done
ensure_directories

source_dir="$SOURCE_ROOT/opensbi-v1.8.1"
build_dir="$BUILD_ROOT/opensbi-v1.8.1"
firmware_dir="$TOOLS_ROOT/opensbi"
firmware_bin="$firmware_dir/fw_dynamic.bin"
firmware_elf="$firmware_dir/fw_dynamic.elf"
build_info="$firmware_dir/build-info.json"

if (( force )); then
    printf 'Forcing a clean OpenSBI source checkout and rebuild...\n'
    safe_remove_tool_path "$source_dir"
    safe_remove_tool_path "$build_dir"
    safe_remove_tool_path "$firmware_dir"
elif [[ -f $firmware_bin && -f $firmware_elf && -f $build_info ]]; then
    metadata_commit=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["opensbiCommit"])' "$build_info" 2>/dev/null || true)
    metadata_sha=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["firmwareSha256"])' "$build_info" 2>/dev/null || true)
    metadata_elf_sha=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["elfSha256"])' "$build_info" 2>/dev/null || true)
    if [[ $metadata_commit == "$OPEN_SBI_COMMIT" &&
        $metadata_sha == "$(sha256_file "$firmware_bin")" &&
        $metadata_elf_sha == "$(sha256_file "$firmware_elf")" ]]; then
        printf 'OpenSBI %s is already built from %s.\n' "$OPEN_SBI_VERSION" "$OPEN_SBI_COMMIT"
        printf 'Firmware: %s\n' "$firmware_bin"
        exit 0
    fi
fi

clone_pinned_source "$OPEN_SBI_URL" "$OPEN_SBI_VERSION" "$OPEN_SBI_COMMIT" "$source_dir" OpenSBI
mkdir -p "$build_dir" "$firmware_dir"

printf 'Building OpenSBI %s for the generic platform...\n' "$OPEN_SBI_VERSION"
make -C "$source_dir" \
    O="$build_dir" \
    PLATFORM=generic \
    PLATFORM_RISCV_XLEN=64 \
    CROSS_COMPILE=riscv64-linux-gnu- \
    -j"$(cpu_jobs)"

built_dir="$build_dir/platform/generic/firmware"
[[ -f $built_dir/fw_dynamic.bin && -f $built_dir/fw_dynamic.elf ]] ||
    die "OpenSBI build completed without fw_dynamic artifacts in $built_dir."
install -m 0644 "$built_dir/fw_dynamic.bin" "$firmware_bin"
install -m 0644 "$built_dir/fw_dynamic.elf" "$firmware_elf"

write_build_info "$build_info" \
    "opensbiVersion=$OPEN_SBI_VERSION" \
    "opensbiCommit=$(git -C "$source_dir" rev-parse HEAD)" \
    'platform=generic' \
    'target=riscv64-linux-gnu' \
    "ubuntu=$(source /etc/os-release; printf '%s' "$PRETTY_NAME")" \
    "compiler=$(riscv64-linux-gnu-gcc --version | head -n 1)" \
    "make=$(make --version | head -n 1)" \
    "qemu=$(qemu-system-riscv64 --version | head -n 1)" \
    "gdb=$(gdb-multiarch --version | head -n 1)" \
    "firmwareSha256=$(sha256_file "$firmware_bin")" \
    "elfSha256=$(sha256_file "$firmware_elf")"

printf 'OpenSBI %s built successfully from source.\n' "$OPEN_SBI_VERSION"
printf 'Firmware: %s\n' "$firmware_bin"
printf "Next: './wsl/test-opensbi.sh' or './wsl/setup-uboot.sh'\n"
