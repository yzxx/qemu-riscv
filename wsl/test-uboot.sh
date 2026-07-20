#!/usr/bin/env bash

set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=wsl/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

timeout_seconds=10
while (( $# )); do
    case $1 in
        --timeout) [[ $# -ge 2 ]] || die '--timeout requires a value in seconds.'; timeout_seconds=$2; shift 2 ;;
        *) die "Usage: $0 [--timeout SECONDS]" ;;
    esac
done

require_ubuntu_2204_wsl2
require_command qemu-system-riscv64
require_command timeout
validate_uint timeout "$timeout_seconds" 5 30
ensure_directories

firmware="$TOOLS_ROOT/opensbi/fw_dynamic.bin"
opensbi_info="$TOOLS_ROOT/opensbi/build-info.json"
uboot="$TOOLS_ROOT/uboot/uboot.elf"
uboot_info="$TOOLS_ROOT/uboot/build-info.json"
log="$ARTIFACT_ROOT/uboot.log"
host_log="$ARTIFACT_ROOT/uboot-host.log"
serial_log="$ARTIFACT_ROOT/uboot-serial.log"
[[ -f $firmware && -f $opensbi_info ]] || die "OpenSBI artifacts are missing. Run './wsl/setup-opensbi.sh' first."
[[ -f $uboot && -f $uboot_info ]] || die "U-Boot artifacts are missing. Run './wsl/setup-uboot.sh' first."

python3 - "$opensbi_info" "$uboot_info" "$OPEN_SBI_COMMIT" "$UBOOT_COMMIT" <<'PY'
import json, sys
opensbi = json.load(open(sys.argv[1], encoding="utf-8"))
uboot = json.load(open(sys.argv[2], encoding="utf-8"))
if opensbi.get("opensbiCommit") != sys.argv[3]:
    raise SystemExit("OpenSBI metadata does not match the pinned source.")
if uboot.get("ubootCommit") != sys.argv[4] or uboot.get("defconfig") != "qemu-riscv64_smode_defconfig":
    raise SystemExit("U-Boot metadata does not match the pinned source and configuration.")
PY
[[ $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["firmwareSha256"])' "$opensbi_info") == "$(sha256_file "$firmware")" ]] ||
    die "OpenSBI firmware checksum does not match $opensbi_info."
[[ $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["elfSha256"])' "$uboot_info") == "$(sha256_file "$uboot")" ]] ||
    die "U-Boot ELF checksum does not match $uboot_info."

printf 'Testing OpenSBI -> U-Boot for up to %s seconds...\n' "$timeout_seconds"
: >"$host_log"
: >"$serial_log"
set +e
timeout --signal=TERM --kill-after=1 "${timeout_seconds}s" \
    qemu-system-riscv64 \
    -machine virt -cpu rv64 -smp 1 -m 256M \
    -bios "$firmware" -kernel "$uboot" \
    -display none -serial "file:$serial_log" -monitor none \
    </dev/null >"$host_log" 2>&1
status=$?
set -e
[[ $status == 0 || $status == 124 || $status == 137 ]] || die "QEMU failed with exit code $status. See $log."
cat "$host_log" "$serial_log" >"$log"
cat "$log"
grep -Eq 'OpenSBI v1\.8(\.1)?' "$log" || die "OpenSBI v1.8 banner was not detected. See $log."
grep -Eq 'Domain0 Next Address[[:space:]]+:[[:space:]]+0x0000000080200000' "$log" || die 'OpenSBI did not hand off to 0x80200000.'
grep -Eq 'Domain0 Next Mode[[:space:]]+:[[:space:]]+S-mode' "$log" || die 'OpenSBI did not report an S-mode handoff.'
grep -Eq 'U-Boot 2025\.01' "$log" || die 'The U-Boot 2025.01 banner was not detected.'
grep -Eq '^=>' "$log" || die 'The U-Boot prompt was not detected.'
printf 'PASS: OpenSBI handed off to U-Boot in S-mode.\n'
