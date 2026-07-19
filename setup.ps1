[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = $PSScriptRoot
$cacheDir = Join-Path $repoRoot '.cache'
$qemuDir = Join-Path $repoRoot '.tools\qemu'
$installer = Join-Path $cacheDir 'qemu-w64-setup-20260501.exe'
$downloadUrl = 'https://qemu.weilnetz.de/w64/qemu-w64-setup-20260501.exe'
$expectedSha512 = '3d6b996bb904666f3b7ff62bed233b2d21dffe96f512af0a7151cfcc828bc5c8f9b62623cf2a9d363a3ae48111761f4630cce776eacb9b70d83e61e6ae50de47'
$qemuExe = Join-Path $qemuDir 'qemu-system-riscv64.exe'

if (Test-Path -LiteralPath $qemuExe) {
    Write-Host "QEMU is already installed: $qemuExe"
    & $qemuExe --version
    exit 0
}

New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
New-Item -ItemType Directory -Force -Path $qemuDir | Out-Null

if (-not (Test-Path -LiteralPath $installer)) {
    Write-Host 'Downloading the pinned 2026-05-01 QEMU build for Windows (about 190 MB)...'
    Invoke-WebRequest -Uri $downloadUrl -OutFile $installer
}

$actualSha512 = (Get-FileHash -LiteralPath $installer -Algorithm SHA512).Hash.ToLowerInvariant()
if ($actualSha512 -ne $expectedSha512) {
    throw "QEMU installer checksum mismatch. Delete '$installer' and retry."
}

Write-Host "Installing QEMU into $qemuDir ..."
$installProcess = Start-Process -FilePath $installer -ArgumentList @('/S', "/D=$qemuDir") -Wait -PassThru
if ($installProcess.ExitCode -ne 0) {
    throw "QEMU installer failed with exit code $($installProcess.ExitCode)."
}
if (-not (Test-Path -LiteralPath $qemuExe)) {
    throw "Installation finished, but qemu-system-riscv64.exe was not found in '$qemuDir'."
}

Write-Host 'Environment is ready.'
& $qemuExe --version
Write-Host "Run '.\setup-opensbi.ps1' to build OpenSBI from source."
