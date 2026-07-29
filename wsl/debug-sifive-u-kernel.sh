#!/usr/bin/env bash

set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=wsl/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

gdb_port=1234
break_symbol=macb_probe
tui=0
while (( $# )); do
    case $1 in
        --gdb-port) [[ $# -ge 2 ]] || die '--gdb-port requires a value.'; gdb_port=$2; shift 2 ;;
        --break) [[ $# -ge 2 ]] || die '--break requires a kernel symbol.'; break_symbol=$2; shift 2 ;;
        --tui) tui=1; shift ;;
        *) die "Usage: $0 [--gdb-port PORT] [--break SYMBOL] [--tui]" ;;
    esac
done
validate_uint gdb-port "$gdb_port" 1 65535
[[ $break_symbol =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || die 'Invalid kernel symbol.'

require_ubuntu_2204_wsl2
for command_name in gdb-multiarch python3 qemu-system-riscv64; do require_command "$command_name"; done
ensure_directories

firmware="$TOOLS_ROOT/opensbi/fw_dynamic.bin"
uboot="$TOOLS_ROOT/uboot-sifive-u/u-boot.elf"
fit="$TOOLS_ROOT/sifive-u-sdk/sifive-u.itb"
opensbi_dtb="$TOOLS_ROOT/sifive-u-sdk/sifive-u-opensbi.dtb"
vmlinux="$TOOLS_ROOT/linux-sifive-u/vmlinux"
serial_log="$ARTIFACT_ROOT/sifive-u-kernel-debug-serial.log"
qemu_log="$ARTIFACT_ROOT/sifive-u-kernel-debug-qemu.log"
[[ -f $firmware && -f $uboot && -f $fit && -f $opensbi_dtb && -f $vmlinux ]] ||
    die "Kernel debug artifacts are missing. Run './wsl/setup-sifive-u-sdk.sh' first."

python3 - "$gdb_port" <<'PY'
import socket
import sys

sock = socket.socket()
try:
    sock.bind(("127.0.0.1", int(sys.argv[1])))
except OSError as exc:
    raise SystemExit(f"GDB port {sys.argv[1]} is unavailable: {exc}")
finally:
    sock.close()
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
    -machine sifive_u -smp 5 -m 8G \
    -bios "$firmware" -dtb "$opensbi_dtb" -kernel "$uboot" \
    -device "loader,file=$fit,addr=0x90000000,force-raw=on" \
    -nic user -S -gdb "tcp:127.0.0.1:$gdb_port" \
    -display none -serial "file:$serial_log" -monitor none \
    >"$qemu_log" 2>&1 &
qemu_pid=$!
sleep 1
kill -0 "$qemu_pid" 2>/dev/null || die "QEMU exited before GDB connected. See $qemu_log."

printf 'QEMU is paused at reset; GDB will continue through firmware and stop at %s.\n' "$break_symbol"
printf 'Serial output: %s\n' "$serial_log"
gdb_args=(-q)
(( tui )) && gdb_args+=(-tui)
gdb-multiarch "${gdb_args[@]}" "$vmlinux" \
    -ex 'set confirm off' \
    -ex 'set architecture riscv:rv64' \
    -ex 'set breakpoint pending on' \
    -ex "target extended-remote 127.0.0.1:$gdb_port" \
    -ex 'add-inferior' \
    -ex 'inferior 2' \
    -ex 'attach 2' \
    -ex "file \"$vmlinux\"" \
    -ex 'set schedule-multiple on' \
    -ex "hbreak $break_symbol" \
    -ex 'continue'

printf 'QEMU stopped. Serial log: %s\n' "$serial_log"
