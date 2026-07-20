#!/usr/bin/env bash

set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=wsl/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

timeout_seconds=5
while (( $# )); do
    case $1 in
        --timeout) [[ $# -ge 2 ]] || die '--timeout requires a value in seconds.'; timeout_seconds=$2; shift 2 ;;
        *) die "Usage: $0 [--timeout SECONDS]" ;;
    esac
done

require_ubuntu_2204_wsl2
require_command qemu-system-riscv64
require_command timeout
validate_uint timeout "$timeout_seconds" 1 30
ensure_directories

firmware="$TOOLS_ROOT/opensbi/fw_dynamic.bin"
build_info="$TOOLS_ROOT/opensbi/build-info.json"
log="$ARTIFACT_ROOT/opensbi.log"
host_log="$ARTIFACT_ROOT/opensbi-host.log"
serial_log="$ARTIFACT_ROOT/opensbi-serial.log"
[[ -f $firmware && -f $build_info ]] || die "OpenSBI artifacts are missing. Run './wsl/setup-opensbi.sh' first."

python3 - "$build_info" "$OPEN_SBI_VERSION" "$OPEN_SBI_COMMIT" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
if data.get("opensbiVersion") != sys.argv[2] or data.get("opensbiCommit") != sys.argv[3]:
    raise SystemExit("OpenSBI build metadata does not match the pinned source.")
PY
[[ $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["firmwareSha256"])' "$build_info") == "$(sha256_file "$firmware")" ]] ||
    die "OpenSBI firmware checksum does not match $build_info."

printf 'Booting source-built OpenSBI for up to %s seconds...\n' "$timeout_seconds"
: >"$host_log"
: >"$serial_log"
set +e
timeout --signal=TERM --kill-after=1 "${timeout_seconds}s" \
    qemu-system-riscv64 \
    -machine virt -cpu rv64 -smp 1 -m 128M \
    -bios "$firmware" -display none -serial "file:$serial_log" -monitor none \
    >"$host_log" 2>&1
status=$?
set -e
[[ $status == 0 || $status == 124 || $status == 137 ]] || die "QEMU failed with exit code $status. See $log."
cat "$host_log" "$serial_log" >"$log"
cat "$log"
grep -Eq 'OpenSBI v1\.8(\.1)?' "$log" || die "OpenSBI v1.8 banner was not detected. See $log."
printf 'PASS: QEMU executed the source-built OpenSBI v1.8.1 firmware.\n'
