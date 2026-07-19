[CmdletBinding()]
param(
    [ValidateRange(1, 256)]
    [int]$HartCount = 1,

    [ValidateRange(16, 1048576)]
    [int]$MemoryMiB = 128
)

$ErrorActionPreference = 'Stop'
$qemuDir = Join-Path $PSScriptRoot '.tools\qemu'
$qemuExe = Join-Path $qemuDir 'qemu-system-riscv64.exe'
$firmwareBin = Join-Path $PSScriptRoot '.tools\opensbi\fw_dynamic.bin'

if (-not (Test-Path -LiteralPath $qemuExe)) {
    throw "QEMU is not installed. Run '.\setup.ps1' first."
}
if (-not (Test-Path -LiteralPath $firmwareBin)) {
    throw "Custom OpenSBI firmware is not built. Run '.\setup-opensbi.ps1' first."
}

Write-Host "Starting the QEMU RISC-V virt machine with custom OpenSBI: $firmwareBin"
Write-Host 'Press Ctrl+A, then X to quit QEMU.'

& $qemuExe `
    -machine virt `
    -cpu rv64 `
    -smp $HartCount `
    -m "${MemoryMiB}M" `
    -bios $firmwareBin `
    -nographic
