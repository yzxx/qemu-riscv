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

if (-not (Test-Path -LiteralPath $qemuExe)) {
    throw "QEMU is not installed. Run '.\setup.ps1' first."
}

Write-Host 'Starting the QEMU RISC-V virt machine with bundled OpenSBI.'
Write-Host 'Press Ctrl+A, then X to quit QEMU.'

& $qemuExe `
    -machine virt `
    -cpu rv64 `
    -smp $HartCount `
    -m "${MemoryMiB}M" `
    -bios default `
    -nographic
