[CmdletBinding()]
param(
    [ValidateRange(1, 256)]
    [int]$HartCount = 1,

    [ValidateRange(64, 1048576)]
    [int]$MemoryMiB = 256
)

$ErrorActionPreference = 'Stop'
$qemuExe = Join-Path $PSScriptRoot '.tools\qemu\qemu-system-riscv64.exe'
$firmwareBin = Join-Path $PSScriptRoot '.tools\opensbi\fw_dynamic.bin'
$ubootElf = Join-Path $PSScriptRoot '.tools\uboot\uboot.elf'

if (-not (Test-Path -LiteralPath $qemuExe)) {
    throw "QEMU is not installed. Run '.\setup.ps1' first."
}
if (-not (Test-Path -LiteralPath $firmwareBin)) {
    throw "Custom OpenSBI firmware is not built. Run '.\setup-opensbi.ps1' first."
}
if (-not (Test-Path -LiteralPath $ubootElf)) {
    throw "U-Boot is not installed. Run '.\setup-uboot.ps1' first."
}

Write-Host 'Starting: QEMU -> OpenSBI (M-mode) -> U-Boot (S-mode).'
Write-Host 'Press Ctrl+A, release both keys, then press X to quit QEMU.'

& $qemuExe `
    -machine virt `
    -cpu rv64 `
    -smp $HartCount `
    -m "${MemoryMiB}M" `
    -bios $firmwareBin `
    -kernel $ubootElf `
    -nographic
