#!/usr/bin/env bash

set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=wsl/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

stop=0
gdb_port=1236
while (( $# )); do
    case $1 in
        --stop) stop=1; shift ;;
        --gdb-port) [[ $# -ge 2 ]] || die '--gdb-port requires a value.'; gdb_port=$2; shift 2 ;;
        *) die "Usage: $0 [--stop] [--gdb-port PORT]" ;;
    esac
done

validate_uint gdb-port "$gdb_port" 1 65535
ensure_directories
pid_file="$ARTIFACT_ROOT/sifive-u-kernel-vscode-qemu.pid"
serial_log="$ARTIFACT_ROOT/sifive-u-kernel-vscode-serial.log"
qemu_log="$ARTIFACT_ROOT/sifive-u-kernel-vscode-qemu.log"

stop_qemu() {
    [[ -f $pid_file ]] || { printf 'No sifive_u kernel QEMU process is recorded.\n'; return; }
    local pid actual expected
    pid=$(<"$pid_file")
    [[ $pid =~ ^[1-9][0-9]*$ ]] || { rm -f -- "$pid_file"; die "Invalid QEMU PID file: $pid_file"; }
    if [[ -d /proc/$pid ]]; then
        actual=$(readlink -f "/proc/$pid/exe" 2>/dev/null || true)
        expected=$(readlink -f "$(command -v qemu-system-riscv64)")
        [[ $actual == "$expected" ]] || die "Refusing to stop PID $pid because it is not qemu-system-riscv64."
        kill "$pid" 2>/dev/null || true
        for _ in {1..50}; do [[ ! -d /proc/$pid ]] && break; sleep 0.1; done
        [[ ! -d /proc/$pid ]] || kill -KILL "$pid" 2>/dev/null || true
        printf 'Stopped sifive_u kernel QEMU process %s.\n' "$pid"
    fi
    rm -f -- "$pid_file"
}

if (( stop )); then
    require_command qemu-system-riscv64
    stop_qemu
    exit 0
fi

require_ubuntu_2204_wsl2
for command_name in python3 qemu-system-riscv64; do require_command "$command_name"; done
firmware="$TOOLS_ROOT/opensbi/fw_dynamic.bin"
uboot="$TOOLS_ROOT/uboot-sifive-u/u-boot.elf"
fit="$TOOLS_ROOT/sifive-u-sdk/sifive-u.itb"
opensbi_dtb="$TOOLS_ROOT/sifive-u-sdk/sifive-u-opensbi.dtb"
vmlinux="$TOOLS_ROOT/linux-sifive-u/vmlinux"
[[ -f $firmware && -f $uboot && -f $fit && -f $opensbi_dtb && -f $vmlinux ]] ||
    die "Kernel debug artifacts are missing. Run './wsl/setup-sifive-u-sdk.sh' first."
[[ ! -f $pid_file ]] || stop_qemu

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

: >"$serial_log"
: >"$qemu_log"
printf 'Starting sifive_u kernel QEMU GDB server on 127.0.0.1:%s...\n' "$gdb_port"
# An asynchronous command in non-interactive Bash otherwise receives /dev/null
# as stdin. Keep fd 0 explicit so the VS Code task terminal remains interactive.
qemu-system-riscv64 \
    -machine sifive_u -smp 5 -m 8G \
    -bios "$firmware" -dtb "$opensbi_dtb" -kernel "$uboot" \
    -device "loader,file=$fit,addr=0x90000000,force-raw=on" \
    -nic user -S -gdb "tcp:127.0.0.1:$gdb_port" \
    -display none -serial stdio -monitor none \
    <&0 > >(tee -a "$serial_log") 2>"$qemu_log" &
qemu_pid=$!
printf '%s\n' "$qemu_pid" >"$pid_file"

cleanup_qemu() {
    if kill -0 "$qemu_pid" 2>/dev/null; then
        kill "$qemu_pid" 2>/dev/null || true
        wait "$qemu_pid" 2>/dev/null || true
    fi
    if [[ -f $pid_file && $(<"$pid_file") == "$qemu_pid" ]]; then rm -f -- "$pid_file"; fi
}
trap cleanup_qemu EXIT TERM INT
sleep 1
if ! kill -0 "$qemu_pid" 2>/dev/null; then
    printf 'SIFIVE_KERNEL_QEMU_ERROR: %s:1: QEMU exited before GDB connected.\n' "$qemu_log"
    wait "$qemu_pid" || true
    exit 1
fi
printf 'sifive_u kernel GDB server ready on 127.0.0.1:%s\n' "$gdb_port"
printf 'QEMU serial is displayed in this terminal. Continue debugging to see boot output.\n'
wait "$qemu_pid"
