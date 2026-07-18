[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = $PSScriptRoot
$cacheDir = Join-Path $repoRoot '.cache'
$ubootDir = Join-Path $repoRoot '.tools\uboot'
$package = Join-Path $cacheDir 'u-boot-qemu_2025.01-3_all.deb'
$downloadUrl = 'https://deb.debian.org/debian/pool/main/u/u-boot/u-boot-qemu_2025.01-3_all.deb'
$expectedSha256 = 'f43cb84dbb23bca2853b5422e28bc03d7b174dd19f41030990fd1e5fdade5234'
$ubootElf = Join-Path $ubootDir 'uboot.elf'

if (Test-Path -LiteralPath $ubootElf) {
    Write-Host "U-Boot is already installed: $ubootElf"
    exit 0
}

if (-not (Get-Command tar.exe -ErrorAction SilentlyContinue)) {
    throw 'tar.exe is required. It is included with current Windows versions.'
}

New-Item -ItemType Directory -Force -Path $cacheDir, $ubootDir | Out-Null
if (-not (Test-Path -LiteralPath $package)) {
    Write-Host 'Downloading Debian U-Boot 2025.01-3 for QEMU (about 2.3 MB)...'
    Invoke-WebRequest -Uri $downloadUrl -OutFile $package
}

$actualSha256 = (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actualSha256 -ne $expectedSha256) {
    throw "U-Boot package checksum mismatch. Delete '$package' and retry."
}

$extractDir = Join-Path $cacheDir ('.uboot-extract-' + [Guid]::NewGuid().ToString('N'))
$cachePrefix = [IO.Path]::GetFullPath($cacheDir).TrimEnd('\') + '\'
try {
    New-Item -ItemType Directory -Path $extractDir | Out-Null
    & tar.exe -xf $package -C $extractDir
    if ($LASTEXITCODE -ne 0) { throw 'Failed to extract the Debian package.' }

    $dataArchive = Join-Path $extractDir 'data.tar.xz'
    & tar.exe -xf $dataArchive -C $extractDir
    if ($LASTEXITCODE -ne 0) { throw 'Failed to extract data.tar.xz.' }

    $sourceElf = Join-Path $extractDir 'usr\lib\u-boot\qemu-riscv64_smode\uboot.elf'
    if (-not (Test-Path -LiteralPath $sourceElf)) {
        throw 'The qemu-riscv64_smode U-Boot ELF was not found in the package.'
    }
    Copy-Item -LiteralPath $sourceElf -Destination $ubootElf
}
finally {
    $resolvedExtractDir = [IO.Path]::GetFullPath($extractDir)
    if ((Test-Path -LiteralPath $extractDir) -and $resolvedExtractDir.StartsWith($cachePrefix)) {
        Remove-Item -LiteralPath $extractDir -Recurse -Force
    }
}

Write-Host "U-Boot is ready: $ubootElf"
Write-Host "Run '.\test-uboot.ps1' to verify the OpenSBI -> U-Boot boot chain."
