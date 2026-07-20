#!/usr/bin/env bash

set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=wsl/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

gdb_port=1234
harts=1
memory=128
tui=0
while (( $# )); do
    case $1 in
        --gdb-port) [[ $# -ge 2 ]] || die '--gdb-port requires a value.'; gdb_port=$2; shift 2 ;;
        --harts) [[ $# -ge 2 ]] || die '--harts requires a value.'; harts=$2; shift 2 ;;
        --memory) [[ $# -ge 2 ]] || die '--memory requires a value in MiB.'; memory=$2; shift 2 ;;
        --tui) tui=1; shift ;;
        *) die "Usage: $0 [--gdb-port PORT] [--harts N] [--memory MiB] [--tui]" ;;
    esac
done

require_ubuntu_2204_wsl2
for command_name in qemu-system-riscv64 gdb-multiarch python3; do require_command "$command_name"; done
validate_uint gdb-port "$gdb_port" 1 65535
validate_uint harts "$harts" 1 256
validate_uint memory "$memory" 16 1048576
ensure_directories

firmware="$TOOLS_ROOT/opensbi/fw_dynamic.bin"
symbols="$TOOLS_ROOT/opensbi/fw_dynamic.elf"
serial_log="$ARTIFACT_ROOT/opensbi-debug-serial.log"
qemu_log="$ARTIFACT_ROOT/opensbi-debug-qemu.log"
[[ -f $firmware && -f $symbols ]] || die "OpenSBI debug artifacts are missing. Run './wsl/setup-opensbi.sh' first."

python3 - "$gdb_port" <<'PY'
import socket, sys
s = socket.socket()
try:
    s.bind(("127.0.0.1", int(sys.argv[1])))
except OSError as exc:
    raise SystemExit(f"GDB port {sys.argv[1]} is unavailable: {exc}")
finally:
    s.close()
PY

qemu_pid=
cleanup() {
    if [[ -n ${qemu_pid:-} && -d /proc/$qemu_pid ]]; then
        actual=$(readlink -f "/proc/$qemu_pid/exe" 2>/dev/null || true)
        expected=$(readlink -f "$(command -v qemu-system-riscv64)")
        if [[ $actual == "$expected" ]]; then
            kill "$qemu_pid" 2>/dev/null || true
            wait "$qemu_pid" 2>/dev/null || true
        fi
    fi
}
trap cleanup EXIT TERM

: >"$serial_log"
: >"$qemu_log"
qemu-system-riscv64 \
    -machine virt -cpu rv64 -smp "$harts" -m "${memory}M" \
    -bios "$firmware" -S -gdb "tcp:127.0.0.1:$gdb_port" \
    -display none -serial "file:$serial_log" -monitor none \
    > >(tee -a "$serial_log") 2>"$qemu_log" &
qemu_pid=$!
sleep 1
kill -0 "$qemu_pid" 2>/dev/null || die "QEMU exited before GDB connected. See $qemu_log."

printf 'QEMU is paused; GDB server: 127.0.0.1:%s\n' "$gdb_port"
printf 'GDB will stop at 0x80000000 <_start>. Use si for one instruction and q to quit.\n'
gdb_args=(-q)
(( tui )) && gdb_args+=(-tui)
# $pc below is intentionally evaluated by GDB rather than Bash.
# shellcheck disable=SC2016
gdb-multiarch "${gdb_args[@]}" \
    -ex 'set confirm off' \
    -ex 'set architecture riscv:rv64' \
    -ex "target remote 127.0.0.1:$gdb_port" \
    -ex "symbol-file -o 0x80000000 $symbols" \
    -ex 'break *0x80000000' \
    -ex 'display/i $pc' \
    -ex 'continue'

printf 'QEMU stopped. Serial log: %s\n' "$serial_log"
