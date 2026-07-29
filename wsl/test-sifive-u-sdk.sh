#!/usr/bin/env bash

set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=wsl/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

timeout_seconds=75
while (( $# )); do
    case $1 in
        --timeout)
            [[ $# -ge 2 ]] || die '--timeout requires a value in seconds.'
            timeout_seconds=$2
            shift 2
            ;;
        *) die "Usage: $0 [--timeout SECONDS]" ;;
    esac
done

require_ubuntu_2204_wsl2
for command_name in qemu-system-riscv64 timeout; do require_command "$command_name"; done
validate_uint timeout "$timeout_seconds" 15 180
ensure_directories

firmware="$TOOLS_ROOT/opensbi/fw_dynamic.bin"
uboot="$TOOLS_ROOT/uboot-sifive-u/u-boot.elf"
fit="$TOOLS_ROOT/sifive-u-sdk/sifive-u.itb"
opensbi_dtb="$TOOLS_ROOT/sifive-u-sdk/sifive-u-opensbi.dtb"
info="$TOOLS_ROOT/sifive-u-sdk/build-info.json"
host_log="$ARTIFACT_ROOT/sifive-u-sdk-host.log"
serial_log="$ARTIFACT_ROOT/sifive-u-sdk-serial.log"
log="$ARTIFACT_ROOT/sifive-u-sdk.log"
[[ -f $firmware && -f $uboot && -f $fit && -f $opensbi_dtb && -f $info ]] ||
    die "sifive_u SDK artifacts are missing. Run './wsl/setup-sifive-u-sdk.sh' first."

python3 - "$info" "$OPEN_SBI_COMMIT" "$UBOOT_COMMIT" "$LINUX_COMMIT" \
    "$BUSYBOX_COMMIT" <<'PY'
import json
import sys

info = json.load(open(sys.argv[1], encoding="utf-8"))
expected = {
    "opensbiCommit": sys.argv[2],
    "ubootCommit": sys.argv[3],
    "linuxCommit": sys.argv[4],
    "busyboxCommit": sys.argv[5],
    "machine": "sifive_u",
    "linuxMacDriver": "macb",
}
bad = [key for key, value in expected.items() if info.get(key) != value]
if bad:
    raise SystemExit("SDK metadata mismatch: " + ", ".join(bad))
PY

printf 'Testing the complete sifive_u network SDK for up to %s seconds...\n' "$timeout_seconds"
: >"$host_log"
: >"$serial_log"
set +e
timeout --signal=TERM --kill-after=2 "${timeout_seconds}s" \
    qemu-system-riscv64 \
    -machine sifive_u -smp 5 -m 8G \
    -bios "$firmware" -dtb "$opensbi_dtb" -kernel "$uboot" \
    -device "loader,file=$fit,addr=0x90000000,force-raw=on" \
    -nic user \
    -display none -serial "file:$serial_log" -monitor none \
    </dev/null >"$host_log" 2>&1
status=$?
set -e
[[ $status == 0 || $status == 124 || $status == 137 ]] ||
    die "QEMU failed with exit code $status. See $log."
cat "$host_log" "$serial_log" >"$log"
cat "$log"

grep -Eq 'OpenSBI v1\.8(\.1)?' "$log" || die 'OpenSBI v1.8 was not detected.'
grep -Eq 'Boot HART ID[[:space:]]+:[[:space:]]+1' "$log" ||
    die 'OpenSBI did not select the deterministic U54 boot hart 1.'
grep -Eq 'Domain0 Next Mode[[:space:]]+:[[:space:]]+S-mode' "$log" ||
    die 'OpenSBI did not hand off in S-mode.'
grep -Eq 'U-Boot 2025\.01' "$log" || die 'U-Boot 2025.01 was not detected.'
grep -Eq 'Linux version 6\.6' "$log" || die 'Linux 6.6 was not detected.'
grep -Eqi 'macb|Cadence.*GEM' "$log" || die 'The Cadence GEM/macb driver was not detected.'
grep -Eq 'eth0' "$log" || die 'The eth0 interface was not detected.'
grep -Eq 'NETWORK_READY' "$log" || die 'ARP/IPv4/ICMP validation did not reach the QEMU gateway.'
grep -Eq 'SDK_READY' "$log" || die 'The BusyBox SDK readiness marker was not detected.'
printf 'PASS: sifive_u booted through OpenSBI and U-Boot into Linux with GEM/PHY networking.\n'
printf 'Log: %s\n' "$log"
