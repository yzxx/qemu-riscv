#!/usr/bin/env bash

set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=wsl/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

gdb_port=1235
while (( $# )); do
    case $1 in
        --gdb-port) [[ $# -ge 2 ]] || die '--gdb-port requires a value.'; gdb_port=$2; shift 2 ;;
        *) die "Usage: $0 [--gdb-port PORT]" ;;
    esac
done

require_ubuntu_2204_wsl2
for command_name in qemu-system-riscv64 gdb-multiarch python3; do require_command "$command_name"; done
validate_uint gdb-port "$gdb_port" 1 65535
ensure_directories

firmware="$TOOLS_ROOT/opensbi/fw_dynamic.bin"
symbols="$TOOLS_ROOT/opensbi/fw_dynamic.elf"
gdb_log="$ARTIFACT_ROOT/opensbi-gdb-test.log"
qemu_log="$ARTIFACT_ROOT/opensbi-gdb-test-qemu.log"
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

qemu-system-riscv64 \
    -machine virt -cpu rv64 -smp 1 -m 128M \
    -bios "$firmware" -S -gdb "tcp:127.0.0.1:$gdb_port" \
    -display none -serial null -monitor none >"$qemu_log" 2>&1 &
qemu_pid=$!
cleanup() {
    if [[ -d /proc/$qemu_pid ]]; then
        actual=$(readlink -f "/proc/$qemu_pid/exe" 2>/dev/null || true)
        expected=$(readlink -f "$(command -v qemu-system-riscv64)")
        if [[ $actual == "$expected" ]]; then
            kill "$qemu_pid" 2>/dev/null || true
            wait "$qemu_pid" 2>/dev/null || true
        fi
    fi
}
trap cleanup EXIT TERM
sleep 1
kill -0 "$qemu_pid" 2>/dev/null || die "QEMU exited before GDB connected. See $qemu_log."

# $pc below is intentionally evaluated by GDB rather than Bash.
# shellcheck disable=SC2016
gdb-multiarch -q -batch \
    -ex 'set confirm off' \
    -ex 'set pagination off' \
    -ex 'set architecture riscv:rv64' \
    -ex "target remote 127.0.0.1:$gdb_port" \
    -ex "symbol-file -o 0x80000000 \"$symbols\"" \
    -ex 'info line *_start' \
    -ex 'break *0x80000000' \
    -ex continue \
    -ex 'printf "PC_BEFORE=0x%lx\n", $pc' \
    -ex 'x/i $pc' \
    -ex stepi \
    -ex 'printf "PC_AFTER=0x%lx\n", $pc' \
    -ex 'x/i $pc' \
    -ex 'break *sbi_init' \
    -ex continue \
    -ex 'printf "AT_SBI_INIT=0x%lx\n", $pc' \
    -ex 'info line *$pc' \
    >"$gdb_log" 2>&1

cat "$gdb_log"
grep -Eq 'fw_base\.S.*address 0x80000000|0x80000000.*fw_base\.S' "$gdb_log" || die '_start did not map to fw_base.S.'
grep -q 'PC_BEFORE=0x80000000' "$gdb_log" || die 'GDB did not stop before the first OpenSBI instruction.'
pc_before=$(sed -n 's/^PC_BEFORE=//p' "$gdb_log" | head -n 1)
pc_after=$(sed -n 's/^PC_AFTER=//p' "$gdb_log" | head -n 1)
[[ -n $pc_after && $pc_after != "$pc_before" ]] || die 'GDB stepi did not advance the program counter.'
grep -Eq 'sbi_init\.c.*sbi_init|sbi_init.*sbi_init\.c' "$gdb_log" || die 'sbi_init did not map to sbi_init.c.'
grep -q 'AT_SBI_INIT=' "$gdb_log" || die 'GDB did not stop at sbi_init.'
printf 'PASS: GDB stepped the first OpenSBI instruction and resolved assembly/C sources.\n'
