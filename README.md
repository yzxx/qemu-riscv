# QEMU RISC-V + OpenSBI 测试环境

## sifive_u 网络驱动学习 SDK

仓库新增一条独立的 Ubuntu 22.04 WSL2 启动链，用于学习 SoC MAC、MDIO/PHY 和 Linux
网络协议栈：

```text
QEMU sifive_u
  -> 自建 OpenSBI v1.8.1（M-mode）
  -> 自建 U-Boot v2025.01（S-mode）
  -> 自建 Linux v6.6
  -> BusyBox 1.36.1 initramfs
  -> Cadence GEM / macb + 模拟 Marvell PHY
```

启动时通过 OpenSBI 官方的 `cold-boot-harts` 设备树配置固定使用 U54 hart 1，避免多核 TCG
竞争导致偶发停在 `Starting kernel ...`，同时保留多线程模拟性能。

在位于 WSL2 Linux 文件系统中的仓库执行：

```bash
./wsl/setup.sh
./wsl/setup-sifive-u-sdk.sh
./wsl/test-sifive-u-sdk.sh
./wsl/start-sifive-u-sdk.sh
```

内核驱动调试入口：

```bash
./wsl/debug-sifive-u-kernel.sh --break macb_probe --tui
./wsl/debug-sifive-u-kernel.sh --break mdiobus_register --tui
./wsl/debug-sifive-u-kernel.sh --break phy_probe --tui
```

也可在 WSL 模式的 VS Code 中选择
`Debug Linux GMAC/macb (WSL/QEMU sifive_u)`，自动启动 QEMU 并停在 `macb_probe()`；串口会
直接显示在对应的任务终端中。

完整的产物说明、网络实验和调试步骤见
[docs/sifive-u-network-sdk.md](docs/sifive-u-network-sdk.md)。该平台使用 Cadence GEM，对应 Linux
`macb` 驱动，并不是 Synopsys DWMAC/`stmmac`。

这个仓库在 Windows 上安装项目私有的 QEMU 和 MSYS2/RISC-V 交叉工具链，从官方源码构建 OpenSBI v1.8.1，并验证 RISC-V 启动流程。所有工具都位于 `.tools/`，不依赖系统 `PATH`，也不使用 QEMU 自带的 OpenSBI。

## 快速开始

在 PowerShell 中执行：

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\setup.ps1
.\setup-opensbi.ps1
.\setup-uboot.ps1
.\test-opensbi.ps1
.\test-uboot.ps1
```

## Ubuntu 22.04 WSL2 工作流

WSL2 工作流与 Windows/MSYS2 工作流并行存在。Linux 侧使用 Ubuntu 22.04 自带的
QEMU、GNU RISC-V 交叉编译器和 `gdb-multiarch`，但 OpenSBI 与 U-Boot 仍从固定的
官方源码版本自行构建，不使用 QEMU 内置 OpenSBI。

先在 PowerShell 中检查已经安装的 Ubuntu 22.04 WSL2，并输出克隆当前开发分支的命令：

```powershell
.\setup-wsl.ps1
```

存在多个发行版时可显式选择注册名称：

```powershell
.\setup-wsl.ps1 -Distribution Ubuntu-22.04
```

按照脚本输出，把仓库克隆到 `~/src/qemu-riscv`。不要直接在 `/mnt/c` 下构建，避免
Windows 与 Linux 之间的权限、符号链接、大小写和 DWARF 源码路径问题。进入 Linux
文件系统中的仓库后执行：

```bash
./wsl/setup.sh
./wsl/setup-opensbi.sh
./wsl/setup-uboot.sh
./wsl/test-opensbi.sh
./wsl/test-uboot.sh
./wsl/test-debug-opensbi.sh
```

Linux 构建产物位于 `.tools/wsl/`，测试日志位于 `artifacts/wsl/`。重复运行构建脚本
会复用提交和校验和均有效的产物；需要重新获取固定源码并干净构建时使用：

```bash
./wsl/setup-opensbi.sh --force
./wsl/setup-uboot.sh --force
```

交互启动支持 hart 数量和内存参数：

```bash
./wsl/start-opensbi.sh --harts 4 --memory 512
./wsl/start-uboot.sh --harts 4 --memory 512
```

按 `Ctrl+A`，全部松开后再按 `X` 退出 QEMU。

### 在 WSL2 中调试 OpenSBI

命令行调试默认停在 `0x80000000 <_start>`：

```bash
./wsl/debug-opensbi.sh --tui
```

GDB 中可使用 `si` 单步机器指令、`layout asm` 查看反汇编、`layout regs` 同时查看
寄存器。端口占用时可指定 `--gdb-port 1235`。退出 GDB 后脚本只清理本次启动的
QEMU，串口和诊断日志分别写入 `artifacts/wsl/opensbi-debug-serial.log` 与
`artifacts/wsl/opensbi-debug-qemu.log`。

Ubuntu 22.04 的 QEMU 6.2 会让 OpenSBI v1.8.1 选择 `semihosting` 控制台；测试和
调试脚本会同时收集 QEMU/semihosting 与 UART 输出，不应把 UART 日志为空误判为
固件没有运行。`test-debug-opensbi.sh` 会自动验证 `_start`、一次 `stepi` 以及
`fw_base.S`、`sbi_init.c` 的 DWARF 映射。

从 Windows PowerShell 使用 Remote-WSL 打开 Linux 仓库：

```powershell
code --remote wsl+Ubuntu-22.04 /home/<Linux用户名>/src/qemu-riscv
```

如果发行版启用了 Windows 可执行文件互操作，也可在 Linux 仓库中执行 `code .`。
WSL 初始化脚本会在仓库根目录创建 `src -> .tools/wsl/src` 符号链接，因此 VS Code
Explorer 启动后会自动显示顶层 `src`，可直接浏览 OpenSBI、U-Boot、Linux 和 BusyBox
源码；该链接和源码目录均不会提交到 Git。
打开项目并信任本地工作区后选择：

- `Debug OpenSBI (WSL/QEMU)`：运行到 `sbi_init`，用于 C 源码调试。
- `Debug OpenSBI First Instruction (WSL/Assembly)`：先停在 QEMU 复位向量；按一次
  “继续”后停在尚未执行的 `_start`。

机器指令单步在 Debug Console 中执行 `-exec stepi`；`F11` 是源码级单步，不能替代
`stepi`。调试期间选择 `WSL: start OpenSBI QEMU GDB server` 任务终端即可查看实时
QEMU/OpenSBI 控制台输出。

测试通过时会看到 OpenSBI banner，以及：

```text
PASS: QEMU executed the source-built OpenSBI v1.8.1 firmware.
```

测试日志保存在 `artifacts/`。独立 OpenSBI 测试在数秒后自动终止 QEMU，因为该测试没有提供 S-mode 内核。

强制重新下载 OpenSBI 源码并执行干净构建：

```powershell
.\setup-opensbi.ps1 -Force
```

## 交互启动

```powershell
.\start-opensbi.ps1
```

可指定 hart 数量和内存：

```powershell
.\start-opensbi.ps1 -HartCount 4 -MemoryMiB 512
```

交互脚本使用 QEMU 的 `-nographic` 串口/monitor 复用模式。按住 `Ctrl` 后按一下 `A`，全部松开，再按 `X` 退出 QEMU。需要查看快捷键帮助时，按 `Ctrl+A` 后再按 `H`。

## 单步调试 OpenSBI

首次使用先确保调试器已安装，然后启动调试会话：

```powershell
.\setup-opensbi.ps1
.\debug-opensbi.ps1
```

脚本使用 `-S` 让 QEMU 停在复位态，在 `127.0.0.1:1234` 启动 GDB server，
加载 `fw_dynamic.elf` 的调试符号，并自动运行到 OpenSBI `_start`。进入 GDB 后
常用命令如下：

```text
si                 单步执行一条机器指令
ni                 单步并跨过函数调用
info registers     查看寄存器
x/10i $pc          反汇编当前 PC 后的 10 条指令
bt                 查看调用栈
c                  继续运行
q                  退出 GDB，并由脚本关闭 QEMU
```

GDB 支持在终端中显示汇编 TUI。执行 `debug-opensbi.ps1` 并停在 `_start` 后输入：

```text
layout asm         显示当前 PC 附近的反汇编
layout regs        同时显示寄存器和反汇编
si                 执行一条机器指令
```

执行一次 `si` 后可直接按 `Enter` 重复上一条命令。需要查看更多指令或退出 TUI 时使用：

```text
x/10i $pc                  查看当前 PC 后的 10 条指令
disassemble /r _start      反汇编 _start，并显示指令编码
info registers             查看全部寄存器
tui disable                退出 TUI，返回普通 GDB 命令行
```

OpenSBI 的入口汇编源码位于
`.tools/src/opensbi-v1.8.1/firmware/fw_base.S`。可在编辑器中打开该文件，也可在 GDB
中查看 `_start` 附近的源码：

```text
directory .tools/src/opensbi-v1.8.1/firmware
list fw_base.S:48
```

当前汇编对象没有可靠的 DWARF 行号，执行位置无法保证自动跟随到正确的 `.S` 源码行；
调试时应以 `layout asm` 显示的实际机器指令为准，同时对照 `fw_base.S` 阅读。

端口被占用时可改用 `.\debug-opensbi.ps1 -GdbPort 1235`。OpenSBI 的串口输出
记录在 `artifacts/opensbi-debug-serial.log`，QEMU 诊断信息记录在
`artifacts/opensbi-debug-qemu.log`。

### 在 VS Code 中调试

1. 用 VS Code 打开仓库目录，并安装工作区推荐的 Microsoft C/C++ 扩展。
2. 执行 `.\setup.ps1` 和 `.\setup-opensbi.ps1`，确保 QEMU、固件和 GDB 已就绪。
3. 打开“运行和调试”，选择调试配置并按 `F5`：

   - `Debug OpenSBI (Windows/QEMU)`：停在 `sbi_init`，适合 C 源码调试。
   - `Debug OpenSBI First Instruction (Windows/Assembly)`：停在固件第一条指令
     `0x80000000 <_start>`，适合从入口逐条执行汇编。

VS Code 会通过后台任务启动暂停状态的 QEMU、连接 GDB、重定位 PIE 调试符号，
然后自动运行到 OpenSBI 的 C 初始化入口 `sbi_init`。可以使用调试工具栏的源码单步按钮、
寄存器视图、监视表达式以及 Debug Console；需要查看逐条汇编时，在命令面板执行
`Debug: Open Disassembly View`。停止调试时，`postDebugTask` 会校验记录的 PID 和
可执行文件路径后关闭本项目启动的 QEMU，不会按进程名批量终止其他虚拟机。

汇编配置使用 `.tools/opensbi/fw_dynamic-symbols.elf`。该文件保留函数和汇编符号，
但移除会与 PIE 入口地址重叠的无效 DWARF 行号，因此 VS Code 不会再错误跳转到
`sbi_console.c`。启动该配置后调试器先停在 QEMU 复位向量 `0x1000`；按一次
“继续”会执行 QEMU 的跳板并在尚未执行的 `0x80000000 <_start>` 停住。此后在
Debug Console 中执行下面的命令，每次只执行一条机器指令：

```text
-exec stepi
```

第一次输入后，可以按 `↑` 再按 `Enter` 重复执行。`F11` 是 VS Code 的源码级
“单步进入”，会寻找下一条带源码行号的指令；汇编配置特意使用了不含 DWARF 行号的
符号文件，因此按 `F11` 可能直接运行到程序结束，不能用它代替 `stepi`。其他实用命令：

```text
-exec nexti             跨过函数调用，执行一条机器指令
-exec x/10i $pc         查看当前 PC 后的 10 条指令
-exec info registers    查看寄存器
```

也可运行 `.\debug-opensbi.ps1`，直接在 GDB 中使用 `si`。

VS Code 调试串口和 QEMU 日志分别保存在
`artifacts/opensbi-vscode-serial.log` 与 `artifacts/opensbi-vscode-qemu.log`。
工作区将 `debug.onTaskErrors` 设为 `debugAnyway`，避免 OpenSBI 交叉编译源码的
IntelliSense 诊断被误认为 QEMU 后台任务失败；QEMU 或 GDB 真正启动失败时，调试
连接仍会直接报错并终止。

调试期间可打开 VS Code 的“终端”面板，选择
`Windows: start OpenSBI QEMU GDB server` 任务终端，直接查看 QEMU/OpenSBI 串口输出，
不需要通过日志查看。调试停在 `sbi_init` 时串口尚未初始化，按 `F5` 继续运行后
即可看到 OpenSBI banner。该终端连接的是真实 QEMU `stdio`，并同时将输出备份到
`artifacts/opensbi-vscode-serial.log`。

## 启动配置

- 架构：RISC-V 64 位（`rv64`）
- 机器：QEMU `virt`
- QEMU：固定使用 2026-05-01 Windows 构建（安装包经过 SHA-512 校验）
- OpenSBI：官方 v1.8.1，源码提交 `74434f255873d74e56cc50aa762d1caf24c099f8`
- 构建：MSYS2、Python、GNU Make、RISC-V GCC、Clang/LLD、`PLATFORM=generic`
- 固件：`.tools/opensbi/fw_dynamic.bin`，通过显式 `-bios` 参数加载
- 控制台：串口标准输入输出

源码位于 `.tools/src/opensbi-v1.8.1`，独立构建目录位于 `.tools/build/opensbi-v1.8.1`。由于 MSYS2 的 bare-metal GNU linker 不支持 OpenSBI 要求的 PIE，固件使用官方支持的完整 LLVM 模式 `LLVM=1 PLATFORM_RISCV_XLEN=64` 构建；RISC-V GCC 也安装在同一工具链中。最终目录还包含 `fw_dynamic.elf` 和记录源码、编译器、链接器、GNU Make、固件 SHA-256 的 `build-info.json`。这些下载和构建产物均不提交到 Git。

OpenSBI v1.8.1 是 v1.8 的补丁发行版，上游固件 banner 显示为 `OpenSBI v1.8`；测试会同时校验 `build-info.json` 中的 v1.8.1 tag 和完整源码提交，以确认固件来源。

后续启动 Linux 时，可使用相同的自建 OpenSBI，并加入 `-kernel`、`-initrd` 和 `-append "console=ttyS0 ..."`。

## OpenSBI 启动 U-Boot

从官方源码构建 RISC-V S-mode U-Boot，并使用自行构建的 OpenSBI 验证完整启动链：

```powershell
.\setup-uboot.ps1
.\test-uboot.ps1
```

强制重新获取 U-Boot 源码并执行干净构建：

```powershell
.\setup-uboot.ps1 -Force
```

成功时会依次看到 OpenSBI、`Domain0 Next Mode: S-mode`、U-Boot banner 和 `=>` 命令提示符。交互启动：

```powershell
.\start-uboot.ps1
```

启动链为：

```text
QEMU virt -> source-built OpenSBI v1.8.1 (M-mode) -> source-built U-Boot v2025.01 (S-mode)
```

U-Boot 固定使用官方 tag `v2025.01`，并校验源码提交
`6d41f0a39d6423c8e57e92ebbe9f8c0333a63f72`。源码位于
`.tools/src/u-boot-v2025.01`，使用 `qemu-riscv64_smode_defconfig`、本地 MSYS2
host GCC、RISC-V bare-metal GCC 和 LLD 构建。为适配 Windows/MSYS2 和当前
bare-metal 工具链，脚本会处理 CRLF 依赖文件、Git symlink，并关闭需要构建
EFI shared helper app 的 `EFI_LOADER` 相关配置；串口控制台、`booti` 和 extlinux
能力保持可用。

最终产物为 `.tools/uboot/uboot.elf` 和 `.tools/uboot/u-boot.bin`；同目录的
`build-info.json` 记录源码版本、提交、配置、工具版本和产物 SHA-256。源码、
构建中间文件及最终产物均位于 `.tools/`，不会提交到 Git。
