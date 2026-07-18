# QEMU RISC-V + OpenSBI 测试环境

这个仓库在 Windows 上安装一份项目私有的 QEMU，并启动 QEMU 自带的 OpenSBI 固件进行验证。脚本直接使用 `.tools/qemu` 中的工具，不依赖系统 `PATH`。

## 快速开始

在 PowerShell 中执行：

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\setup.ps1
.\test-opensbi.ps1
```

测试通过时会看到 OpenSBI banner，以及：

```text
PASS: QEMU started the RISC-V virt machine and executed OpenSBI.
```

测试日志保存在 `artifacts/`。脚本在数秒后自动终止 QEMU，因为当前测试只启动固件，没有提供 S-mode 内核。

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
- 固件：该 QEMU 构建自带的 OpenSBI（`-bios default`）
- 控制台：串口标准输入输出

后续启动 Linux 时，可在这些参数后加入 `-kernel`、`-initrd` 和 `-append "console=ttyS0 ..."`。

## OpenSBI 启动 U-Boot

安装 Debian stable 提供的 RISC-V S-mode U-Boot，并自动验证完整启动链：

```powershell
.\setup-uboot.ps1
.\test-uboot.ps1
```

成功时会依次看到 OpenSBI、`Domain0 Next Mode: S-mode`、U-Boot banner 和 `=>` 命令提示符。交互启动：

```powershell
.\start-uboot.ps1
```

启动链为：

```text
QEMU virt -> OpenSBI (M-mode) -> U-Boot 2025.01-3 (S-mode)
```

U-Boot ELF 位于 `.tools/uboot/uboot.elf`，来源软件包固定为 Debian `u-boot-qemu_2025.01-3_all.deb` 并进行 SHA-256 校验。
