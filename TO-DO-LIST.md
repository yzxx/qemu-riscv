# TO-DO List

## 已完成

- [x] 增加基于 Ubuntu 22.04 WSL2 的完整构建与 GDB 调试方案。

  开始开发时必须新建独立 Git 分支，不直接在当前主分支上实施。

  规划将 OpenSBI、U-Boot、QEMU、RISC-V GDB 和源码统一放在 WSL2 Linux
  环境中，并通过 VS Code Remote - WSL 进行开发和调试。项目源码优先放在 WSL2
  自身的 Linux 文件系统中，避免 Windows、MSYS2 和 WSL 之间的源码路径映射、
  DWARF 路径及进程管理问题。

  预期覆盖：

  - 从源码构建 OpenSBI 和 U-Boot。
  - 使用 Linux QEMU 和 RISC-V GDB 调试第一条指令、C 源码及汇编。
  - 在 VS Code 中查看源码、寄存器、反汇编和 QEMU 串口终端。
  - 支持后续调试 U-Boot、Linux 内核和多核启动流程。
  - 在迁移方案成熟前保留现有 Windows/MSYS2 工作流。
