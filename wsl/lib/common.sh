#!/usr/bin/env bash

set -Eeuo pipefail

WSL_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
REPO_ROOT=$(cd -- "$WSL_DIR/.." && pwd -P)
TOOLS_ROOT="$REPO_ROOT/.tools/wsl"
SOURCE_ROOT="$TOOLS_ROOT/src"
BUILD_ROOT="$TOOLS_ROOT/build"
ARTIFACT_ROOT="$REPO_ROOT/artifacts/wsl"

# These constants are consumed by scripts which source this library.
# shellcheck disable=SC2034
OPEN_SBI_VERSION=v1.8.1
# shellcheck disable=SC2034
OPEN_SBI_COMMIT=74434f255873d74e56cc50aa762d1caf24c099f8
# shellcheck disable=SC2034
OPEN_SBI_URL=https://github.com/riscv-software-src/opensbi.git
# shellcheck disable=SC2034
UBOOT_VERSION=v2025.01
# shellcheck disable=SC2034
UBOOT_COMMIT=6d41f0a39d6423c8e57e92ebbe9f8c0333a63f72
# shellcheck disable=SC2034
UBOOT_URL=https://github.com/u-boot/u-boot.git
# shellcheck disable=SC2034
LINUX_VERSION=v6.6
# shellcheck disable=SC2034
LINUX_COMMIT=ffc253263a1375a65fa6c9f62a893e9767fbebfa
# shellcheck disable=SC2034
LINUX_URL=https://github.com/torvalds/linux.git
# shellcheck disable=SC2034
BUSYBOX_VERSION=1.36.1
# shellcheck disable=SC2034
BUSYBOX_TAG=1_36_1
# shellcheck disable=SC2034
BUSYBOX_COMMIT=1a64f6a20aaf6ea4dbba68bbfa8cc1ab7e5c57c4
# shellcheck disable=SC2034
BUSYBOX_URL=https://github.com/mirror/busybox.git

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "Required command '$1' is missing. Run './wsl/setup.sh' first."
}

require_ubuntu_2204_wsl2() {
    [[ -r /etc/os-release ]] || die 'Cannot read /etc/os-release.'
    # shellcheck disable=SC1091
    source /etc/os-release
    [[ ${ID:-} == ubuntu && ${VERSION_ID:-} == 22.04 ]] ||
        die "Ubuntu 22.04 is required; detected ${ID:-unknown} ${VERSION_ID:-unknown}."
    grep -Eqi 'microsoft.*wsl2' /proc/sys/kernel/osrelease ||
        die 'This workflow must run inside WSL2.'
    case "$REPO_ROOT/" in
        /mnt/*) die "Clone the repository into the WSL Linux filesystem, for example ~/src/qemu-riscv." ;;
    esac
}

ubuntu_pretty_name() {
    # shellcheck disable=SC1091
    source /etc/os-release
    printf '%s' "$PRETTY_NAME"
}

ensure_directories() {
    mkdir -p "$TOOLS_ROOT" "$SOURCE_ROOT" "$BUILD_ROOT" "$ARTIFACT_ROOT"
    if [[ ! -e $REPO_ROOT/src && ! -L $REPO_ROOT/src ]]; then
        ln -s .tools/wsl/src "$REPO_ROOT/src"
    fi
}

safe_remove_tool_path() {
    local target resolved_root resolved_target
    target=$1
    [[ -e $target || -L $target ]] || return 0
    resolved_root=$(realpath -m -- "$TOOLS_ROOT")/
    resolved_target=$(realpath -m -- "$target")
    [[ $resolved_target/ == "$resolved_root"* ]] ||
        die "Refusing to remove path outside $TOOLS_ROOT: $resolved_target"
    rm -rf -- "$resolved_target"
}

clone_pinned_source() {
    local url=$1 tag=$2 commit=$3 destination=$4 label=$5 actual attempt
    if [[ -d $destination/.git ]]; then
        actual=$(git -C "$destination" rev-parse HEAD 2>/dev/null || true)
        [[ $actual == "$commit" ]] && return 0
    fi

    for attempt in 1 2 3; do
        safe_remove_tool_path "$destination"
        printf 'Cloning %s %s (attempt %d of 3)...\n' "$label" "$tag" "$attempt"
        if git -c advice.detachedHead=false -c http.version=HTTP/1.1 clone \
            --depth 1 --branch "$tag" "$url" "$destination"; then
            break
        fi
        [[ $attempt == 3 ]] && die "$label clone failed after 3 attempts."
        sleep 2
    done

    actual=$(git -C "$destination" rev-parse HEAD)
    [[ $actual == "$commit" ]] || die "$label commit mismatch: expected $commit, got $actual."
}

sha256_file() {
    sha256sum -- "$1" | awk '{print $1}'
}

cpu_jobs() {
    local jobs
    jobs=$(nproc 2>/dev/null || printf '1')
    [[ $jobs =~ ^[1-9][0-9]*$ ]] || jobs=1
    printf '%s' "$jobs"
}

validate_uint() {
    local name=$1 value=$2 min=$3 max=$4
    [[ $value =~ ^[0-9]+$ ]] || die "$name must be an integer."
    (( value >= min && value <= max )) || die "$name must be between $min and $max."
}

write_build_info() {
    local output=$1
    shift
    python3 - "$output" "$@" <<'PY'
import json
import pathlib
import sys
from datetime import datetime, timezone

path = pathlib.Path(sys.argv[1])
pairs = (item.split("=", 1) for item in sys.argv[2:])
data = {key: value for key, value in pairs}
data["builtAtUtc"] = datetime.now(timezone.utc).isoformat()
path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
PY
}
