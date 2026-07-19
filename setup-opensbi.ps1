[CmdletBinding()]
param(
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$repoRoot = $PSScriptRoot
$cacheDir = Join-Path $repoRoot '.cache'
$toolsDir = Join-Path $repoRoot '.tools'
$msysRoot = Join-Path $toolsDir 'msys64'
$bashExe = Join-Path $msysRoot 'usr\bin\bash.exe'
$sourceDir = Join-Path $toolsDir 'src\opensbi-v1.8.1'
$buildDir = Join-Path $toolsDir 'build\opensbi-v1.8.1'
$firmwareDir = Join-Path $toolsDir 'opensbi'
$firmwareBin = Join-Path $firmwareDir 'fw_dynamic.bin'
$firmwareElf = Join-Path $firmwareDir 'fw_dynamic.elf'
$firmwareSymbolsElf = Join-Path $firmwareDir 'fw_dynamic-symbols.elf'
$buildInfoPath = Join-Path $firmwareDir 'build-info.json'
$llvmObjcopyExe = Join-Path $msysRoot 'ucrt64\bin\llvm-objcopy.exe'

$msysVersion = '20260611'
$msysInstallerName = "msys2-base-x86_64-$msysVersion.sfx.exe"
$msysInstaller = Join-Path $cacheDir $msysInstallerName
$msysUrl = "https://repo.msys2.org/distrib/x86_64/$msysInstallerName"
$msysSha256 = 'c105946e64e08f099ac0e4647461ce762b95333ad211777666476a9a41451d65'
$opensbiVersion = 'v1.8.1'
$opensbiCommit = '74434f255873d74e56cc50aa762d1caf24c099f8'
$opensbiUrl = 'https://github.com/riscv-software-src/opensbi.git'

function Remove-ToolPath {
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return }
    $resolvedTools = [IO.Path]::GetFullPath($toolsDir).TrimEnd('\') + '\'
    $resolvedTarget = [IO.Path]::GetFullPath($Path)
    if (-not $resolvedTarget.StartsWith($resolvedTools, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to remove path outside '$toolsDir': $resolvedTarget"
    }
    Remove-Item -LiteralPath $resolvedTarget -Recurse -Force
}

function Convert-ToMsysPath {
    param([Parameter(Mandatory)][string]$Path)

    $fullPath = [IO.Path]::GetFullPath($Path).Replace('\', '/')
    if ($fullPath -notmatch '^([A-Za-z]):/(.*)$') {
        throw "Cannot convert path to MSYS format: $fullPath"
    }
    return '/' + $Matches[1].ToLowerInvariant() + '/' + $Matches[2]
}

function Invoke-Msys {
    param([Parameter(Mandatory)][string]$Command)

    & $bashExe -lc $Command
    if ($LASTEXITCODE -ne 0) {
        throw "MSYS2 command failed with exit code ${LASTEXITCODE}: $Command"
    }
}

function New-OpenSbiSymbolElf {
    if (-not (Test-Path -LiteralPath $firmwareElf)) {
        throw "Cannot create debug symbols because '$firmwareElf' is missing."
    }
    & $llvmObjcopyExe --strip-debug $firmwareElf $firmwareSymbolsElf
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $firmwareSymbolsElf)) {
        throw "Failed to create '$firmwareSymbolsElf'."
    }
}

New-Item -ItemType Directory -Force -Path $cacheDir, $toolsDir | Out-Null
if (-not (Test-Path -LiteralPath $bashExe)) {
    if (-not (Test-Path -LiteralPath $msysInstaller)) {
        Write-Host "Downloading MSYS2 $msysVersion (about 50 MB)..."
        Invoke-WebRequest -Uri $msysUrl -OutFile $msysInstaller
    }

    $actualMsysSha256 = (Get-FileHash -LiteralPath $msysInstaller -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualMsysSha256 -ne $msysSha256) {
        throw "MSYS2 checksum mismatch. Delete '$msysInstaller' and retry."
    }

    Write-Host "Extracting MSYS2 into $toolsDir ..."
    & $msysInstaller -y "-o$toolsDir"
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $bashExe)) {
        throw 'MSYS2 extraction failed.'
    }
}

$toolCheck = 'export PATH=/ucrt64/bin:/usr/bin; command -v make >/dev/null && command -v python3 >/dev/null && command -v riscv64-unknown-elf-gcc >/dev/null && command -v clang >/dev/null && command -v ld.lld >/dev/null && command -v llvm-objcopy >/dev/null && command -v gdb-multiarch >/dev/null'
& $bashExe -lc $toolCheck
if ($LASTEXITCODE -ne 0) {
    Write-Host 'Updating MSYS2 and installing Python, GNU Make, RISC-V GCC, LLVM, and multiarch GDB...'
    Invoke-Msys 'pacman -Syu --noconfirm'
    Invoke-Msys 'pacman -Syu --noconfirm'
    Invoke-Msys 'pacman -S --needed --noconfirm python make mingw-w64-ucrt-x86_64-riscv64-unknown-elf-toolchain mingw-w64-ucrt-x86_64-llvm mingw-w64-ucrt-x86_64-lld mingw-w64-ucrt-x86_64-clang mingw-w64-ucrt-x86_64-gdb-multiarch'
}

if (-not $Force -and (Test-Path -LiteralPath $firmwareElf) -and
    -not (Test-Path -LiteralPath $firmwareSymbolsElf)) {
    Write-Host 'Creating the assembly-only OpenSBI symbol image...'
    New-OpenSbiSymbolElf
}

if (-not $Force -and (Test-Path -LiteralPath $firmwareBin) -and
    (Test-Path -LiteralPath $firmwareElf) -and
    (Test-Path -LiteralPath $firmwareSymbolsElf) -and
    (Test-Path -LiteralPath $buildInfoPath)) {
    $existingInfo = Get-Content -LiteralPath $buildInfoPath -Raw | ConvertFrom-Json
    $existingFirmwareSha256 = (Get-FileHash -LiteralPath $firmwareBin -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($existingInfo.opensbiCommit -eq $opensbiCommit -and
        $existingInfo.firmwareSha256 -eq $existingFirmwareSha256) {
        Write-Host "OpenSBI $opensbiVersion is already built from $opensbiCommit."
        Write-Host "Firmware: $firmwareBin"
        exit 0
    }
}

if ($Force) {
    Write-Host 'Forcing a clean OpenSBI source checkout and rebuild...'
    Remove-ToolPath -Path $sourceDir
    Remove-ToolPath -Path $buildDir
    Remove-ToolPath -Path $firmwareDir
}

$sourceIsValid = $false
if (Test-Path -LiteralPath (Join-Path $sourceDir '.git')) {
    $existingCommitOutput = & git -C $sourceDir rev-parse HEAD 2>$null
    if ($LASTEXITCODE -eq 0) {
        $sourceIsValid = (("$existingCommitOutput").Trim() -eq $opensbiCommit)
    }
}
if (-not $sourceIsValid) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $sourceDir) | Out-Null
    $cloneSucceeded = $false
    foreach ($attempt in 1..3) {
        Remove-ToolPath -Path $sourceDir
        Write-Host "Cloning OpenSBI $opensbiVersion (attempt $attempt of 3)..."
        & git -c advice.detachedHead=false -c http.version=HTTP/1.1 clone `
            --depth 1 --branch $opensbiVersion $opensbiUrl $sourceDir
        if ($LASTEXITCODE -eq 0) {
            $cloneSucceeded = $true
            break
        }
        if ($attempt -lt 3) { Start-Sleep -Seconds 2 }
    }
    if (-not $cloneSucceeded) { throw 'OpenSBI clone failed after 3 attempts.' }
}

$actualCommit = (& git -C $sourceDir rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0 -or $actualCommit -ne $opensbiCommit) {
    throw "OpenSBI source commit mismatch. Expected $opensbiCommit, got $actualCommit."
}

New-Item -ItemType Directory -Force -Path $buildDir, $firmwareDir | Out-Null
$sourceMsys = Convert-ToMsysPath $sourceDir
$buildMsys = Convert-ToMsysPath $buildDir
$jobCount = [Math]::Max(1, [Environment]::ProcessorCount)
# OpenSBI's Makefile misdetects PIE support under MSYS2, so prove the exact
# Clang/LLD link works before overriding only that cached capability result.
$pieCheck = 'export PATH=/ucrt64/bin:/usr/bin; clang --target=riscv64-unknown-elf -mno-relax -fuse-ld=lld -fPIE -nostdlib -Wl,-pie -x c /dev/null -o /tmp/opensbi-pie-test >/dev/null 2>&1'
Invoke-Msys $pieCheck
$buildCommand = "export PATH=/ucrt64/bin:/usr/bin; make -C '$sourceMsys' PLATFORM=generic PLATFORM_RISCV_XLEN=64 LLVM=1 OPENSBI_LD_PIE=y O='$buildMsys' -j$jobCount"
Write-Host "Building OpenSBI $opensbiVersion for the generic platform..."
Invoke-Msys $buildCommand

$builtFirmwareDir = Join-Path $buildDir 'platform\generic\firmware'
$builtBin = Join-Path $builtFirmwareDir 'fw_dynamic.bin'
$builtElf = Join-Path $builtFirmwareDir 'fw_dynamic.elf'
if (-not (Test-Path -LiteralPath $builtBin) -or -not (Test-Path -LiteralPath $builtElf)) {
    throw "OpenSBI build completed without fw_dynamic artifacts in '$builtFirmwareDir'."
}
Copy-Item -LiteralPath $builtBin -Destination $firmwareBin -Force
Copy-Item -LiteralPath $builtElf -Destination $firmwareElf -Force
New-OpenSbiSymbolElf

$compilerVersion = (& $bashExe -lc 'export PATH=/ucrt64/bin:/usr/bin; clang --version | head -n 1').Trim()
$gccVersion = (& $bashExe -lc 'export PATH=/ucrt64/bin:/usr/bin; riscv64-unknown-elf-gcc --version | head -n 1').Trim()
$linkerVersion = (& $bashExe -lc 'export PATH=/ucrt64/bin:/usr/bin; ld.lld --version | head -n 1').Trim()
$makeVersion = (& $bashExe -lc 'make --version | head -n 1').Trim()
$buildInfo = [ordered]@{
    opensbiVersion = $opensbiVersion
    opensbiCommit = $actualCommit
    platform = 'generic'
    target = 'riscv64-unknown-elf'
    toolchainMode = 'LLVM=1'
    compiler = $compilerVersion
    installedGcc = $gccVersion
    linker = $linkerVersion
    make = $makeVersion
    firmwareSha256 = (Get-FileHash -LiteralPath $firmwareBin -Algorithm SHA256).Hash.ToLowerInvariant()
    symbolsElfSha256 = (Get-FileHash -LiteralPath $firmwareSymbolsElf -Algorithm SHA256).Hash.ToLowerInvariant()
    builtAtUtc = [DateTime]::UtcNow.ToString('o')
}
$buildInfo | ConvertTo-Json | Set-Content -LiteralPath $buildInfoPath -Encoding UTF8

Write-Host "OpenSBI $opensbiVersion built successfully from source." -ForegroundColor Green
Write-Host "Firmware: $firmwareBin"
Write-Host "Run '.\test-opensbi.ps1' or '.\test-uboot.ps1' to verify it."
