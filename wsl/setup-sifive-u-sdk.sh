#!/usr/bin/env bash

set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=wsl/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

SDK_LAYOUT_VERSION=2

force=0
case ${1:-} in
    '') ;;
    --force) force=1 ;;
    *) die "Usage: $0 [--force]" ;;
esac

require_ubuntu_2204_wsl2
for command_name in bc bison cpio dtc fdtput flex gcc git gzip make openssl python3 \
    qemu-system-riscv64 riscv64-linux-gnu-gcc riscv64-linux-gnu-objcopy; do
    require_command "$command_name"
done
ensure_directories

opensbi_dir="$TOOLS_ROOT/opensbi"
opensbi_bin="$opensbi_dir/fw_dynamic.bin"

uboot_source="$SOURCE_ROOT/u-boot-v2025.01"
uboot_build="$BUILD_ROOT/u-boot-sifive-u-v2025.01"
uboot_output="$TOOLS_ROOT/uboot-sifive-u"

linux_source="$SOURCE_ROOT/linux-v6.6"
linux_build="$BUILD_ROOT/linux-sifive-u-v6.6"
linux_output="$TOOLS_ROOT/linux-sifive-u"

busybox_source="$SOURCE_ROOT/busybox-1.36.1"
busybox_build="$BUILD_ROOT/busybox-sifive-u-1.36.1"
rootfs_dir="$BUILD_ROOT/rootfs-sifive-u"
rootfs_output="$TOOLS_ROOT/rootfs-sifive-u"

sdk_output="$TOOLS_ROOT/sifive-u-sdk"
uboot_elf="$uboot_output/u-boot.elf"
uboot_bin="$uboot_output/u-boot.bin"
kernel_image="$linux_output/Image"
kernel_elf="$linux_output/vmlinux"
initramfs="$rootfs_output/rootfs.cpio.gz"
qemu_dtb="$sdk_output/sifive-u.dtb"
opensbi_dtb="$sdk_output/sifive-u-opensbi.dtb"
qemu_raw_dtb="$sdk_output/sifive-u.raw.dtb"
qemu_compact_dtb="$sdk_output/sifive-u.compact.dtb"
fit_image="$sdk_output/sifive-u.itb"
build_info="$sdk_output/build-info.json"

if (( force )); then
    printf 'Forcing a clean sifive_u SDK rebuild...\n'
    safe_remove_tool_path "$uboot_build"
    safe_remove_tool_path "$uboot_output"
    safe_remove_tool_path "$linux_build"
    safe_remove_tool_path "$linux_output"
    safe_remove_tool_path "$busybox_build"
    safe_remove_tool_path "$rootfs_dir"
    safe_remove_tool_path "$rootfs_output"
    safe_remove_tool_path "$sdk_output"
fi

if [[ ! -f $opensbi_bin ]]; then
    "$SCRIPT_DIR/setup-opensbi.sh"
fi

if (( ! force )) && [[ -f $uboot_elf && -f $kernel_image && -f $kernel_elf && \
    -f $initramfs && -f $qemu_dtb && -f $opensbi_dtb && -f $fit_image && \
    -f $build_info ]]; then
    if python3 - "$build_info" "$OPEN_SBI_COMMIT" "$UBOOT_COMMIT" \
        "$LINUX_COMMIT" "$BUSYBOX_COMMIT" "$SDK_LAYOUT_VERSION" \
        "$opensbi_bin" "$uboot_elf" "$kernel_image" "$initramfs" \
        "$fit_image" "$qemu_dtb" "$opensbi_dtb" <<'PY'
import hashlib
import json
import sys

info = json.load(open(sys.argv[1], encoding="utf-8"))
expected = {
    "opensbiCommit": sys.argv[2],
    "ubootCommit": sys.argv[3],
    "linuxCommit": sys.argv[4],
    "busyboxCommit": sys.argv[5],
    "machine": "sifive_u",
    "sdkLayoutVersion": sys.argv[6],
}
artifacts = {
    "opensbiSha256": sys.argv[7],
    "ubootSha256": sys.argv[8],
    "kernelSha256": sys.argv[9],
    "initramfsSha256": sys.argv[10],
    "fitSha256": sys.argv[11],
    "dtbSha256": sys.argv[12],
    "opensbiDtbSha256": sys.argv[13],
}
for key, path in artifacts.items():
    digest = hashlib.sha256(open(path, "rb").read()).hexdigest()
    if info.get(key) != digest:
        raise SystemExit(1)
raise SystemExit(0 if all(info.get(k) == v for k, v in expected.items()) else 1)
PY
    then
        printf 'The sifive_u network SDK is already built and version metadata is valid.\n'
        printf 'FIT image: %s\n' "$fit_image"
        printf "Next: './wsl/test-sifive-u-sdk.sh' or './wsl/start-sifive-u-sdk.sh'\n"
        exit 0
    fi
fi

clone_pinned_source "$UBOOT_URL" "$UBOOT_VERSION" "$UBOOT_COMMIT" \
    "$uboot_source" U-Boot
clone_pinned_source "$LINUX_URL" "$LINUX_VERSION" "$LINUX_COMMIT" \
    "$linux_source" Linux
clone_pinned_source "$BUSYBOX_URL" "$BUSYBOX_TAG" "$BUSYBOX_COMMIT" \
    "$busybox_source" BusyBox

if (( ! force )) && [[ -f $uboot_elf && -f $uboot_bin && -x $uboot_build/tools/mkimage ]]; then
    printf 'Reusing completed U-Boot %s sifive_u artifacts.\n' "$UBOOT_VERSION"
else
    mkdir -p "$uboot_build" "$uboot_output"
    printf 'Configuring U-Boot %s for QEMU sifive_u S-mode...\n' "$UBOOT_VERSION"
    make -C "$uboot_source" O="$uboot_build" CROSS_COMPILE=riscv64-linux-gnu- \
        sifive_unleashed_defconfig
    "$uboot_source/scripts/config" --file "$uboot_build/.config" \
        --enable OF_BOARD \
        --disable BINMAN_FDT \
        --disable SPL \
        --enable USE_BOOTARGS \
        --set-str BOOTARGS 'console=ttySIF0,115200 earlycon=sbi root=/dev/ram rw loglevel=7' \
        --set-str BOOTCOMMAND 'bootm 0x90000000'
    make -C "$uboot_source" O="$uboot_build" CROSS_COMPILE=riscv64-linux-gnu- \
        OPENSBI="$opensbi_bin" olddefconfig
    make -C "$uboot_source" O="$uboot_build" CROSS_COMPILE=riscv64-linux-gnu- \
        OPENSBI="$opensbi_bin" -j"$(cpu_jobs)"
    [[ -f $uboot_build/u-boot && -f $uboot_build/u-boot.bin && -x $uboot_build/tools/mkimage ]] ||
        die "U-Boot build did not produce u-boot, u-boot.bin, and tools/mkimage."
    install -m 0644 "$uboot_build/u-boot" "$uboot_elf"
    install -m 0644 "$uboot_build/u-boot.bin" "$uboot_bin"
fi

if (( ! force )) && [[ -f $kernel_image && -f $kernel_elf && \
    -f $linux_output/System.map && -f $linux_output/config ]]; then
    printf 'Reusing completed Linux %s sifive_u artifacts.\n' "$LINUX_VERSION"
else
    mkdir -p "$linux_build" "$linux_output"
    printf 'Configuring Linux %s for sifive_u networking and source debugging...\n' "$LINUX_VERSION"
    make -C "$linux_source" O="$linux_build" ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- defconfig
    "$linux_source/scripts/config" --file "$linux_build/.config" \
        --enable BLK_DEV_INITRD \
        --enable RD_GZIP \
        --enable DEVTMPFS \
        --enable DEVTMPFS_MOUNT \
        --enable PACKET \
        --enable UNIX \
        --enable INET \
        --enable IPV6 \
        --enable NETDEVICES \
        --enable ETHERNET \
        --enable NET_VENDOR_CADENCE \
        --enable MACB \
        --enable PHYLIB \
        --enable MARVELL_PHY \
        --enable DEBUG_KERNEL \
        --enable DEBUG_INFO \
        --disable DEBUG_INFO_NONE \
        --enable DEBUG_INFO_DWARF4 \
        --disable DEBUG_INFO_DWARF5 \
        --enable GDB_SCRIPTS \
        --enable DYNAMIC_DEBUG \
        --enable DEBUG_FS \
        --enable FTRACE \
        --enable FUNCTION_TRACER \
        --enable KPROBES \
        --enable KALLSYMS_ALL
    make -C "$linux_source" O="$linux_build" ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- olddefconfig
    printf 'Building Linux %s...\n' "$LINUX_VERSION"
    make -C "$linux_source" O="$linux_build" ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- \
        -j"$(cpu_jobs)" Image vmlinux
    [[ -f $linux_build/arch/riscv/boot/Image && -f $linux_build/vmlinux ]] ||
        die 'Linux build did not produce Image and vmlinux.'
    install -m 0644 "$linux_build/arch/riscv/boot/Image" "$kernel_image"
    install -m 0644 "$linux_build/vmlinux" "$kernel_elf"
    install -m 0644 "$linux_build/System.map" "$linux_output/System.map"
    install -m 0644 "$linux_build/.config" "$linux_output/config"
fi

mkdir -p "$busybox_build" "$rootfs_output"
printf 'Building static BusyBox %s...\n' "$BUSYBOX_VERSION"
make -C "$busybox_source" O="$busybox_build" ARCH=riscv \
    CROSS_COMPILE=riscv64-linux-gnu- defconfig
sed -i -e 's/^# CONFIG_STATIC is not set$/CONFIG_STATIC=y/' \
    -e 's/^CONFIG_TC=y$/# CONFIG_TC is not set/' "$busybox_build/.config"
make -C "$busybox_source" O="$busybox_build" ARCH=riscv \
    CROSS_COMPILE=riscv64-linux-gnu- -j"$(cpu_jobs)"

safe_remove_tool_path "$rootfs_dir"
mkdir -p "$rootfs_dir"
make -C "$busybox_source" O="$busybox_build" ARCH=riscv \
    CROSS_COMPILE=riscv64-linux-gnu- CONFIG_PREFIX="$rootfs_dir" install
mkdir -p "$rootfs_dir/dev" "$rootfs_dir/etc" "$rootfs_dir/proc" \
    "$rootfs_dir/sys" "$rootfs_dir/tmp" "$rootfs_dir/run" "$rootfs_dir/root" \
    "$rootfs_dir/usr/share/udhcpc"
cat >"$rootfs_dir/usr/share/udhcpc/default.script" <<'EOF'
#!/bin/sh

case "$1" in
    deconfig)
        ifconfig "$interface" 0.0.0.0
        ;;
    bound|renew)
        if [ -n "${broadcast:-}" ]; then
            ifconfig "$interface" "$ip" netmask "${subnet:-255.255.255.0}" \
                broadcast "$broadcast" up
        else
            ifconfig "$interface" "$ip" netmask "${subnet:-255.255.255.0}" up
        fi
        route del default dev "$interface" 2>/dev/null || true
        set -- $router
        [ -z "${1:-}" ] || route add default gw "$1" dev "$interface"
        : > /etc/resolv.conf
        for server in $dns; do
            echo "nameserver $server" >> /etc/resolv.conf
        done
        ;;
esac
EOF
chmod 0755 "$rootfs_dir/usr/share/udhcpc/default.script"
cat >"$rootfs_dir/init" <<'EOF'
#!/bin/sh

mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mkdir -p /dev/pts
mount -t devpts devpts /dev/pts
mount -t tmpfs tmpfs /run
hostname sifive-u

echo
echo 'sifive_u network driver learning SDK'
echo 'MAC driver: drivers/net/ethernet/cadence/macb_main.c'
echo 'PHY framework: drivers/net/phy/'
echo

ip link set lo up
if ip link show eth0 >/dev/null 2>&1; then
    ip link set eth0 up
    udhcpc -i eth0 -s /usr/share/udhcpc/default.script -q -n -t 5 ||
        echo 'DHCP did not complete; configure eth0 manually.'
    if ping -c 1 -W 2 10.0.2.2 >/dev/null 2>&1; then
        echo 'NETWORK_READY'
    else
        echo 'Gateway ping failed; inspect the MAC, PHY, ARP and IPv4 state.'
    fi
fi

echo 'SDK_READY'
ip addr show
exec setsid cttyhack sh
EOF
chmod 0755 "$rootfs_dir/init"
cat >"$rootfs_dir/etc/resolv.conf" <<'EOF'
nameserver 10.0.2.3
EOF
cat >"$rootfs_dir/etc/issue" <<'EOF'
QEMU sifive_u RISC-V network SDK
EOF

printf 'Packing BusyBox initramfs...\n'
(
    cd "$rootfs_dir"
    find . -print0 | LC_ALL=C sort -z | cpio --null -o --format=newc --quiet
) | gzip -n -9 >"$initramfs"

mkdir -p "$sdk_output"
printf 'Generating the QEMU sifive_u device tree...\n'
qemu-system-riscv64 \
    -machine "sifive_u,dumpdtb=$qemu_raw_dtb" -smp 5 -m 8G \
    -display none -serial none -monitor none -bios none
[[ -s $qemu_raw_dtb ]] || die 'QEMU did not generate a sifive_u DTB.'
dtc -I dtb -O dtb -o "$qemu_compact_dtb" "$qemu_raw_dtb"
fdtput -p -t s "$qemu_compact_dtb" /chosen bootargs \
    'console=ttySIF0,115200 earlycon=sbi root=/dev/ram rw loglevel=7'
dtc -I dtb -O dtb -p 4096 -o "$qemu_dtb" "$qemu_compact_dtb"
rm -f -- "$qemu_raw_dtb" "$qemu_compact_dtb"
[[ -s $qemu_dtb ]] || die 'dtc did not compact and pad the sifive_u DTB.'

# OpenSBI's generic platform accepts CPU phandles in
# /chosen/opensbi-config/cold-boot-harts. QEMU does not assign a phandle to
# cpu@1, so add one in a firmware-only DTB and make the first U54 deterministic.
# The clean DTB above remains embedded in the FIT and is handed to Linux.
cp -- "$qemu_dtb" "$opensbi_dtb"
fdtput -p -t x "$opensbi_dtb" /cpus/cpu@1 phandle 100
fdtput -p -t s "$opensbi_dtb" /chosen/opensbi-config compatible opensbi,config
fdtput -p -t x "$opensbi_dtb" /chosen/opensbi-config cold-boot-harts 100
[[ -s $opensbi_dtb ]] || die 'Failed to create the OpenSBI boot DTB.'

its="$sdk_output/sifive-u.its"
cat >"$its" <<EOF
/dts-v1/;

/ {
    description = "QEMU sifive_u Linux network SDK";
    #address-cells = <1>;

    images {
        kernel {
            description = "Linux $LINUX_VERSION";
            data = /incbin/("$kernel_image");
            type = "kernel";
            arch = "riscv";
            os = "linux";
            compression = "none";
            load = <0x84000000>;
            entry = <0x84000000>;
            hash-1 { algo = "sha256"; };
        };
        ramdisk {
            description = "BusyBox $BUSYBOX_VERSION initramfs";
            data = /incbin/("$initramfs");
            type = "ramdisk";
            arch = "riscv";
            os = "linux";
            load = <0x88000000>;
            hash-1 { algo = "sha256"; };
        };
        fdt {
            description = "QEMU-generated sifive_u device tree";
            data = /incbin/("$qemu_dtb");
            type = "flat_dt";
            arch = "riscv";
            compression = "none";
            hash-1 { algo = "sha256"; };
        };
    };

    configurations {
        default = "conf-1";
        conf-1 {
            description = "OpenSBI -> U-Boot -> Linux";
            kernel = "kernel";
            ramdisk = "ramdisk";
            fdt = "fdt";
        };
    };
};
EOF
"$uboot_build/tools/mkimage" -f "$its" "$fit_image"

write_build_info "$build_info" \
    "sdkLayoutVersion=$SDK_LAYOUT_VERSION" \
    'machine=sifive_u' \
    'bootChain=QEMU -> OpenSBI -> U-Boot -> Linux -> BusyBox' \
    "opensbiVersion=$OPEN_SBI_VERSION" \
    "opensbiCommit=$OPEN_SBI_COMMIT" \
    "ubootVersion=$UBOOT_VERSION" \
    "ubootCommit=$(git -C "$uboot_source" rev-parse HEAD)" \
    'ubootDefconfig=sifive_unleashed_defconfig' \
    "linuxVersion=$LINUX_VERSION" \
    "linuxCommit=$(git -C "$linux_source" rev-parse HEAD)" \
    "busyboxVersion=$BUSYBOX_VERSION" \
    "busyboxCommit=$(git -C "$busybox_source" rev-parse HEAD)" \
    'macModel=Cadence GEM' \
    'linuxMacDriver=macb' \
    'networkBackend=user' \
    "ubuntu=$(ubuntu_pretty_name)" \
    "compiler=$(riscv64-linux-gnu-gcc --version | head -n 1)" \
    "qemu=$(qemu-system-riscv64 --version | head -n 1)" \
    "opensbiSha256=$(sha256_file "$opensbi_bin")" \
    "ubootSha256=$(sha256_file "$uboot_elf")" \
    "kernelSha256=$(sha256_file "$kernel_image")" \
    "initramfsSha256=$(sha256_file "$initramfs")" \
    "fitSha256=$(sha256_file "$fit_image")" \
    "dtbSha256=$(sha256_file "$qemu_dtb")" \
    "opensbiDtbSha256=$(sha256_file "$opensbi_dtb")"

printf '\nsifive_u network SDK built successfully.\n'
printf 'U-Boot:    %s\n' "$uboot_elf"
printf 'Linux:     %s\n' "$kernel_image"
printf 'Kernel ELF:%s\n' "$kernel_elf"
printf 'Initramfs: %s\n' "$initramfs"
printf 'FIT image: %s\n' "$fit_image"
printf "Next: './wsl/test-sifive-u-sdk.sh' or './wsl/start-sifive-u-sdk.sh'\n"
