# QEMU sifive_u 网络驱动学习 SDK

## 目标

这个 SDK 提供完全从源码构建、可复现并可调试的 RISC-V 网络学习环境：

```text
QEMU sifive_u
    │
    ├── OpenSBI v1.8.1             M-mode 固件
    ├── U-Boot v2025.01            S-mode 引导程序
    ├── FIT                         Linux + initramfs + QEMU DTB
    ├── Linux v6.6                  RISC-V 内核和调试符号
    └── BusyBox 1.36.1             最小用户空间
         │
         └── eth0 → Cadence GEM → MDIO → 模拟 Marvell PHY → QEMU user network
```

它适合研究以下内容：

- platform driver 和设备树匹配；
- MAC 寄存器、DMA descriptor ring、中断和 NAPI；
- MDIO 总线、PHY 探测、自动协商、速率和双工状态；
- ARP、IPv4、ICMP、UDP、TCP 以及 socket 数据路径；
- 使用 GDB、dynamic debug、ftrace 和内核日志跟踪驱动。

`sifive_u` 的网卡是 Cadence GEM，Linux 驱动位于
`drivers/net/ethernet/cadence/macb_main.c`。它不是 Synopsys DWMAC，因此不会进入
`drivers/net/ethernet/stmicro/stmmac/`。若目标是专门研究 `stmmac` 寄存器和 descriptor，仍需
真实的 StarFive JH7110/VisionFive 2，或为 QEMU 新增 DWMAC 设备模型。

## 环境要求

- Windows x86-64；
- WSL2 Ubuntu 22.04；
- 仓库必须克隆在 WSL2 Linux 文件系统中，例如 `~/src/qemu-riscv`；
- 不要在 `/mnt/c` 下进行 Linux 内核构建。

PowerShell 可先检查环境并获得克隆命令：

```powershell
.\setup-wsl.ps1 -Distribution Ubuntu-22.04
```

## 构建

在 Ubuntu 22.04 WSL2 中执行：

```bash
cd ~/src/qemu-riscv
./wsl/setup.sh
./wsl/setup-sifive-u-sdk.sh
```

重新构建所有 `sifive_u` 专用产物：

```bash
./wsl/setup-sifive-u-sdk.sh --force
```

源码版本固定如下：

| 组件 | 版本 | 提交 |
|---|---|---|
| OpenSBI | v1.8.1 | `74434f255873d74e56cc50aa762d1caf24c099f8` |
| U-Boot | v2025.01 | `6d41f0a39d6423c8e57e92ebbe9f8c0333a63f72` |
| Linux | v6.6 | `ffc253263a1375a65fa6c9f62a893e9767fbebfa` |
| BusyBox | 1.36.1 | `1a64f6a20aaf6ea4dbba68bbfa8cc1ab7e5c57c4` |

构建脚本使用 `sifive_unleashed_defconfig` 配置 U-Boot，然后切换到 `OF_BOARD`、关闭 SPL，
使 QEMU 可以用自建 OpenSBI 直接把控制权交给 S-mode U-Boot。U-Boot 的默认 `bootcmd` 是：

```text
bootm 0x90000000
```

QEMU loader 在启动前把 FIT 放到该地址。FIT 包含 Linux `Image`、BusyBox initramfs 和由当前
QEMU `sifive_u` machine 自动生成的 DTB。machine 固定使用真实 HiFive Unleashed 的 5 个 hart
和 8 GiB 内存布局，以匹配 `sifive_unleashed_defconfig`。

构建脚本还会生成 `sifive-u-opensbi.dtb`，在 `/chosen/opensbi-config` 中通过
`cold-boot-harts` 指定第一个 U54 hart 1。运行脚本用 `-dtb` 将它交给 OpenSBI，从而消除多线程
TCG 下的冷启动 hart 竞争；Linux 使用 FIT 内不含 OpenSBI 私有配置的 `sifive-u.dtb`。测试会验证
`Boot HART ID: 1`。这既保证启动可重复，也保留多线程 TCG 的交互速度。

## 产物

所有下载和构建产物均被 `.gitignore` 排除：

```text
.tools/wsl/opensbi/fw_dynamic.bin
.tools/wsl/uboot-sifive-u/u-boot.elf
.tools/wsl/linux-sifive-u/Image
.tools/wsl/linux-sifive-u/vmlinux
.tools/wsl/rootfs-sifive-u/rootfs.cpio.gz
.tools/wsl/sifive-u-sdk/sifive-u.dtb
.tools/wsl/sifive-u-sdk/sifive-u-opensbi.dtb
.tools/wsl/sifive-u-sdk/sifive-u.itb
.tools/wsl/sifive-u-sdk/build-info.json
```

其中 `vmlinux` 保留 DWARF4 调试信息，用于 GDB 源码调试。`build-info.json` 记录源码提交、
工具版本和产物 SHA-256。

## 自动测试和交互启动

完整启动测试：

```bash
./wsl/test-sifive-u-sdk.sh
```

测试会检查 OpenSBI、S-mode handoff、U-Boot、Linux、Cadence GEM/macb、`eth0` 和 BusyBox
就绪标志。日志位于：

```text
artifacts/wsl/sifive-u-sdk.log
```

交互启动：

```bash
./wsl/start-sifive-u-sdk.sh
```

禁用外部网络但保留网卡设备：

```bash
./wsl/start-sifive-u-sdk.sh --network none
```

退出 QEMU 时按 `Ctrl+A`，完全松开后再按 `X`。

## MAC 和 PHY 实验

进入 BusyBox shell 后首先检查设备：

```sh
dmesg | grep -Ei 'macb|gem|mdio|phy'
ip -details link show eth0
cat /sys/class/net/eth0/operstate
cat /sys/class/net/eth0/carrier
cat /sys/class/net/eth0/speed
cat /sys/class/net/eth0/duplex
```

DHCP 和基本协议测试：

```sh
udhcpc -i eth0
ip addr show
ip route
cat /proc/net/arp
ping -c 3 10.0.2.2
```

QEMU user network 通常向 guest 分配 `10.0.2.15`，网关为 `10.0.2.2`，DNS 为
`10.0.2.3`。user network 不要求 WSL2 配置 TAP 或管理员权限。

建议按以下顺序阅读内核源码：

1. `macb_probe()`：设备树资源、寄存器、时钟和 netdev 初始化；
2. `macb_mii_init()`：MDIO bus 注册和 PHY 连接；
3. `macb_open()`：descriptor ring、NAPI、IRQ 和 PHY 启动；
4. `macb_start_xmit()`：SKB 到 TX descriptor；
5. `gem_rx()`：RX descriptor 到 SKB；
6. `phy_state_machine()`：PHY 状态机；
7. `__netif_receive_skb()`：进入 Linux 网络协议栈；
8. `ip_rcv()`、`tcp_v4_rcv()`、`udp_rcv()`：L3/L4 接收路径。

## GDB 调试

默认在 `macb_probe` 停止：

```bash
./wsl/debug-sifive-u-kernel.sh --tui
```

指定其他断点：

```bash
./wsl/debug-sifive-u-kernel.sh --break macb_mii_init --tui
./wsl/debug-sifive-u-kernel.sh --break phy_probe --tui
./wsl/debug-sifive-u-kernel.sh --break gem_rx --tui
./wsl/debug-sifive-u-kernel.sh --break macb_start_xmit --tui
```

脚本让 QEMU 在复位状态暂停，加载带符号的 `vmlinux`，设置硬件断点，然后继续运行完整的
OpenSBI 和 U-Boot 启动链。常用 GDB 命令：

```text
list
bt
info registers
p *bp
x/16wx bp->regs
next
step
continue
```

串口和 QEMU 日志分别写入：

```text
artifacts/wsl/sifive-u-kernel-debug-serial.log
artifacts/wsl/sifive-u-kernel-debug-qemu.log
```

## VS Code 调试 GMAC/macb

必须让 VS Code 运行在 WSL 环境中，不能直接在 Windows 扩展主机中使用 Linux GDB。进入 WSL
仓库后执行：

```bash
cd /home/yzxx5/src/qemu-riscv
code .
```

`./wsl/setup.sh` 和各源码构建脚本会自动维护仓库根目录的
`src -> .tools/wsl/src` 符号链接。VS Code Explorer 打开仓库后会自动显示顶层 `src`，其中可
直接进入 `opensbi-v1.8.1`、`u-boot-v2025.01`、`linux-v6.6` 和 `busybox-1.36.1`。
内核调试配置还会通过 VS Code `sourceFileMap` 重写 DWARF 源码路径，因此命中断点后会直接打开
`src/linux-v6.6/...` 下的源文件，而不是显示 `.tools/wsl/src/...` 路径。
调试任务中的 QEMU 串口与 VS Code 的专用终端双向连接；继续运行到 BusyBox Shell 后，先在该
终端内单击以获得输入焦点，即可直接输入 Linux 命令。

确认窗口左下角显示 `WSL: Ubuntu-22.04`，然后：

1. 打开“运行和调试”；
2. 选择 `Debug Linux GMAC/macb (WSL/QEMU sifive_u)`；
3. 按 `F5`。QEMU 会从复位状态执行 OpenSBI 和 U-Boot，并自动停在 `macb_probe()`；
4. 在源码窗口使用 `F10`、`F11`、断点、变量和调用堆栈检查 GEM 初始化；
5. 再按 `F5` 继续启动内核。停止调试时只会结束本配置记录的 QEMU 进程。

QEMU 串口会实时显示在 VS Code“终端”面板中的
`WSL: start sifive_u kernel QEMU GDB server` 任务终端，不需要通过日志查看。串口和 QEMU
诊断信息仍分别备份到：

```text
artifacts/wsl/sifive-u-kernel-vscode-serial.log
artifacts/wsl/sifive-u-kernel-vscode-qemu.log
```

停在 `macb_probe()` 后，可在 Debug Console 增加其他硬件断点：

```text
-exec hbreak macb_mii_init
-exec hbreak phy_probe
-exec hbreak macb_open
-exec hbreak macb_start_xmit
-exec hbreak gem_rx
```

然后按 `F5`。`macb_start_xmit()` 在 DHCP 或执行 `ping 10.0.2.2` 时触发；`gem_rx()` 在收到
ARP、DHCP 或 ICMP 报文时触发。调试配置使用端口 `1236`，与 OpenSBI 默认的 `1234` 分离。
`sifive_u` 的 E51 与 U54 属于不同 CPU 集群。配置按照 QEMU 的异构多核调试要求创建第二个
inferior、附加 U54，并启用 `schedule-multiple`，使全部 hart 一起运行。VS Code C++ 调试器
无法把 RISC-V ELF 自动映射到其架构枚举，因此配置将适配器层的 `targetArchitecture` 设为
`arm64`，仅用于选择 64 位 MIEngine 后端；实际指令集、寄存器和断点仍由 `gdb-multiarch`
根据 RISC-V `vmlinux` 处理。这样可避免 `(Parameter 'arch')`，并在 U54 上命中内核断点。

如果直接在 Windows VS Code 中打开仓库，可选择
`Debug Linux GMAC/macb (Windows -> WSL2)`；该配置通过 `pipeTransport` 在 Ubuntu-22.04 中
运行 GDB。使用 Remote-WSL 打开仓库时仍选择 `Debug Linux GMAC/macb (WSL/QEMU sifive_u)`。

## Dynamic debug 和 ftrace

内核已开启 dynamic debug、debugfs、kprobes 和 function tracer。启动后可执行：

```sh
mount -t debugfs debugfs /sys/kernel/debug
echo 'file drivers/net/ethernet/cadence/macb_main.c +p' \
    > /sys/kernel/debug/dynamic_debug/control
```

跟踪 MAC 驱动函数：

```sh
echo function > /sys/kernel/debug/tracing/current_tracer
echo 'macb_* gem_*' > /sys/kernel/debug/tracing/set_ftrace_filter
echo 1 > /sys/kernel/debug/tracing/tracing_on
ping -c 1 10.0.2.2
echo 0 > /sys/kernel/debug/tracing/tracing_on
cat /sys/kernel/debug/tracing/trace
```

实验结束后清空过滤器：

```sh
echo nop > /sys/kernel/debug/tracing/current_tracer
echo > /sys/kernel/debug/tracing/set_ftrace_filter
```
