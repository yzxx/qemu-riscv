# QEMU RISC-V + OpenSBI 测试环境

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
