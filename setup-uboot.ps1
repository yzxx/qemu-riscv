[CmdletBinding()]
param(
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$repoRoot = $PSScriptRoot
$toolsDir = Join-Path $repoRoot '.tools'
$msysRoot = Join-Path $toolsDir 'msys64'
$bashExe = Join-Path $msysRoot 'usr\bin\bash.exe'
$sourceDir = Join-Path $toolsDir 'src\u-boot-v2025.01'
$ubootDir = Join-Path $toolsDir 'uboot'
$ubootElf = Join-Path $ubootDir 'uboot.elf'
$ubootBin = Join-Path $ubootDir 'u-boot.bin'
$buildInfoPath = Join-Path $ubootDir 'build-info.json'

$ubootVersion = 'v2025.01'
$ubootCommit = '6d41f0a39d6423c8e57e92ebbe9f8c0333a63f72'
$ubootUrl = 'https://github.com/u-boot/u-boot.git'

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

if (-not (Test-Path -LiteralPath $bashExe)) {
    throw "The local MSYS2 toolchain is missing. Run '.\setup-opensbi.ps1' first."
}

$toolCheck = 'export PATH=/usr/bin:/ucrt64/bin; command -v make >/dev/null && command -v python3 >/dev/null && command -v riscv64-unknown-elf-gcc >/dev/null && command -v lld >/dev/null && test -x /usr/bin/gcc && command -v bison >/dev/null && command -v flex >/dev/null && command -v bc >/dev/null && command -v swig >/dev/null && command -v pkg-config >/dev/null && pkg-config --exists gnutls'
& $bashExe -lc $toolCheck
if ($LASTEXITCODE -ne 0) {
    Write-Host 'Installing the U-Boot host build dependencies into the local MSYS2 environment...'
    Invoke-Msys 'pacman -S --needed --noconfirm make python gcc bison flex diffutils bc swig openssl-devel libgnutls-devel pkgconf mingw-w64-ucrt-x86_64-lld mingw-w64-ucrt-x86_64-riscv64-unknown-elf-toolchain'
}

if (-not $Force -and (Test-Path -LiteralPath $ubootElf) -and
    (Test-Path -LiteralPath $ubootBin) -and (Test-Path -LiteralPath $buildInfoPath)) {
    $existingInfo = Get-Content -LiteralPath $buildInfoPath -Raw | ConvertFrom-Json
    $existingElfSha256 = (Get-FileHash -LiteralPath $ubootElf -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($existingInfo.ubootCommit -eq $ubootCommit -and
        $existingInfo.elfSha256 -eq $existingElfSha256) {
        Write-Host "U-Boot $ubootVersion is already built from $ubootCommit."
        Write-Host "ELF image: $ubootElf"
        exit 0
    }
}

if ($Force) {
    Write-Host 'Forcing a clean U-Boot source checkout and rebuild...'
    Remove-ToolPath -Path $sourceDir
    Remove-ToolPath -Path (Join-Path $toolsDir 'build\u-boot-v2025.01')
    Remove-ToolPath -Path $ubootDir
}

$sourceIsValid = $false
if (Test-Path -LiteralPath (Join-Path $sourceDir '.git')) {
    $existingCommitOutput = & git -C $sourceDir rev-parse HEAD 2>$null
    if ($LASTEXITCODE -eq 0) {
        $sourceIsValid = (("$existingCommitOutput").Trim() -eq $ubootCommit)
    }
}
if (-not $sourceIsValid) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $sourceDir) | Out-Null
    $cloneSucceeded = $false
    foreach ($attempt in 1..3) {
        Remove-ToolPath -Path $sourceDir
        Write-Host "Cloning U-Boot $ubootVersion (attempt $attempt of 3)..."
        & git -c advice.detachedHead=false -c http.version=HTTP/1.1 clone `
            --depth 1 --branch $ubootVersion $ubootUrl $sourceDir
        if ($LASTEXITCODE -eq 0) {
            $cloneSucceeded = $true
            break
        }
        if ($attempt -lt 3) { Start-Sleep -Seconds 2 }
    }
    if (-not $cloneSucceeded) { throw 'U-Boot clone failed after 3 attempts.' }
}

$actualCommit = (& git -C $sourceDir rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0 -or $actualCommit -ne $ubootCommit) {
    throw "U-Boot source commit mismatch. Expected $ubootCommit, got $actualCommit."
}

# The native Windows cross compiler writes CRLF dependency files. U-Boot's
# fixdep parser only treats LF as whitespace, so apply the minimal equivalent
# of the upstream portability fix after validating the pristine source commit.
$fixdepPath = Join-Path $sourceDir 'scripts\basic\fixdep.c'
$fixdepText = [IO.File]::ReadAllText($fixdepPath)
$fixdepReplacements = @(
    @("while (*m == ' ' || *m == '\\' || *m == '\n')", "while (*m == ' ' || *m == '\\' || *m == '\n' || *m == '\r')"),
    @("while (*p && *p != ' ' && *p != '\\' && *p != '\n')", "while (*p && *p != ' ' && *p != '\\' && *p != '\n' && *p != '\r')")
)
foreach ($replacement in $fixdepReplacements) {
    if ($fixdepText.Contains($replacement[0])) {
        $fixdepText = $fixdepText.Replace($replacement[0], $replacement[1])
    }
    elseif (-not $fixdepText.Contains($replacement[1])) {
        throw "The expected fixdep source pattern was not found in '$fixdepPath'."
    }
}
[IO.File]::WriteAllText($fixdepPath, $fixdepText, (New-Object Text.UTF8Encoding($false)))

# Git for Windows checks out tracked symlinks as small text files when native
# symlink creation is unavailable. Materialize the only such link used by this
# RISC-V configuration as a regular header copy.
Copy-Item -LiteralPath (Join-Path $sourceDir 'include\linux\ctype.h') `
    -Destination (Join-Path $sourceDir 'include\ctype.h') -Force

New-Item -ItemType Directory -Force -Path $ubootDir | Out-Null
$sourceMsys = Convert-ToMsysPath $sourceDir
$jobCount = [Math]::Max(1, [Environment]::ProcessorCount)
$buildEnvironment = 'export PATH=/usr/bin:/ucrt64/bin; export CROSS_COMPILE=riscv64-unknown-elf-; '
$targetFlags = "HOSTCC=gcc LD='lld -flavor gnu' PLATFORM_CPPFLAGS='-march=rv64imafdc_zicsr_zifencei -mabi=lp64d -mcmodel=medlow -ffixed-x3 -fpic'"

# MSYS2 emulates U-Boot's generated arch symlink as an untracked directory.
# Remove that exact generated path before distclean tries to unlink it.
Remove-ToolPath -Path (Join-Path $sourceDir 'arch\riscv\include\asm\arch')
Write-Host 'Cleaning the U-Boot source tree...'
Invoke-Msys ($buildEnvironment + "make -C '$sourceMsys' distclean")
Write-Host "Configuring U-Boot $ubootVersion for QEMU RISC-V 64-bit S-mode..."
Invoke-Msys ($buildEnvironment + "make -C '$sourceMsys' qemu-riscv64_smode_defconfig")
Invoke-Msys ($buildEnvironment + "cd '$sourceMsys'; scripts/config --disable EFI_LOADER --disable CMD_BOOTEFI_HELLO --disable CMD_BOOTEFI_SELFTEST; make olddefconfig")
Write-Host 'Building the device-tree compiler host tool...'
Invoke-Msys ($buildEnvironment + "make -C '$sourceMsys' HOSTCC=gcc scripts_dtc")
$dtcExe = Join-Path $sourceDir 'scripts\dtc\dtc.exe'
$dtcWithoutExtension = Join-Path $sourceDir 'scripts\dtc\dtc'
if (-not (Test-Path -LiteralPath $dtcExe)) {
    throw "The U-Boot build did not produce '$dtcExe'."
}
Copy-Item -LiteralPath $dtcExe -Destination $dtcWithoutExtension -Force
Write-Host "Building U-Boot $ubootVersion from source..."
Invoke-Msys ($buildEnvironment + "make -C '$sourceMsys' $targetFlags -j$jobCount")

$builtElf = Join-Path $sourceDir 'u-boot'
$builtBin = Join-Path $sourceDir 'u-boot.bin'
if (-not (Test-Path -LiteralPath $builtElf) -or -not (Test-Path -LiteralPath $builtBin)) {
    throw "U-Boot build completed without the expected images in '$sourceDir'."
}
Copy-Item -LiteralPath $builtElf -Destination $ubootElf -Force
Copy-Item -LiteralPath $builtBin -Destination $ubootBin -Force

$compilerVersion = (& $bashExe -lc 'export PATH=/usr/bin:/ucrt64/bin; riscv64-unknown-elf-gcc --version | head -n 1').Trim()
$hostCompilerVersion = (& $bashExe -lc '/usr/bin/gcc --version | head -n 1').Trim()
$linkerVersion = (& $bashExe -lc 'export PATH=/usr/bin:/ucrt64/bin; lld -flavor gnu --version | head -n 1').Trim()
$makeVersion = (& $bashExe -lc 'make --version | head -n 1').Trim()
$buildInfo = [ordered]@{
    ubootVersion = $ubootVersion
    ubootCommit = $actualCommit
    defconfig = 'qemu-riscv64_smode_defconfig'
    configOverrides = @(
        'CONFIG_EFI_LOADER=n'
        'CONFIG_CMD_BOOTEFI_HELLO=n'
        'CONFIG_CMD_BOOTEFI_SELFTEST=n'
    )
    target = 'riscv64-unknown-elf'
    compiler = $compilerVersion
    hostCompiler = $hostCompilerVersion
    linker = $linkerVersion
    make = $makeVersion
    compatibilityPatches = @(
        'fixdep treats CR as dependency-file whitespace'
        'materialize include/ctype.h symlink for Git on Windows'
        'declare zicsr and zifencei for GCC 16/binutils 2.46'
        'use LLD for the PIE link unsupported by bare-metal BFD'
        'materialize the extensionless DTC dependency expected by Make'
    )
    elfSha256 = (Get-FileHash -LiteralPath $ubootElf -Algorithm SHA256).Hash.ToLowerInvariant()
    binarySha256 = (Get-FileHash -LiteralPath $ubootBin -Algorithm SHA256).Hash.ToLowerInvariant()
    builtAtUtc = [DateTime]::UtcNow.ToString('o')
}
$buildInfo | ConvertTo-Json | Set-Content -LiteralPath $buildInfoPath -Encoding UTF8

Write-Host "U-Boot $ubootVersion built successfully from source." -ForegroundColor Green
Write-Host "ELF image: $ubootElf"
Write-Host "Run '.\test-uboot.ps1' to verify the OpenSBI -> U-Boot boot chain."
