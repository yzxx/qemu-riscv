[CmdletBinding()]
param(
    [ValidateRange(5, 30)]
    [int]$TimeoutSeconds = 8
)

$ErrorActionPreference = 'Stop'
$repoRoot = $PSScriptRoot
$qemuExe = Join-Path $repoRoot '.tools\qemu\qemu-system-riscv64.exe'
$firmwareBin = Join-Path $repoRoot '.tools\opensbi\fw_dynamic.bin'
$buildInfoPath = Join-Path $repoRoot '.tools\opensbi\build-info.json'
$ubootElf = Join-Path $repoRoot '.tools\uboot\uboot.elf'
$ubootBuildInfoPath = Join-Path $repoRoot '.tools\uboot\build-info.json'
$artifactDir = Join-Path $repoRoot 'artifacts'
$stdoutLog = Join-Path $artifactDir 'uboot-stdout.log'
$stderrLog = Join-Path $artifactDir 'uboot-stderr.log'

if (-not (Test-Path -LiteralPath $qemuExe)) {
    throw "QEMU is not installed. Run '.\setup.ps1' first."
}
if (-not (Test-Path -LiteralPath $firmwareBin)) {
    throw "Custom OpenSBI firmware is not built. Run '.\setup-opensbi.ps1' first."
}
if (-not (Test-Path -LiteralPath $buildInfoPath)) {
    throw "OpenSBI build metadata is missing. Run '.\setup-opensbi.ps1 -Force' to rebuild."
}
$buildInfo = Get-Content -LiteralPath $buildInfoPath -Raw | ConvertFrom-Json
if ($buildInfo.opensbiVersion -ne 'v1.8.1' -or
    $buildInfo.opensbiCommit -ne '74434f255873d74e56cc50aa762d1caf24c099f8') {
    throw 'The custom OpenSBI firmware was not built from the pinned v1.8.1 source commit.'
}
if (-not (Test-Path -LiteralPath $ubootElf)) {
    throw "U-Boot is not built. Run '.\setup-uboot.ps1' first."
}
if (-not (Test-Path -LiteralPath $ubootBuildInfoPath)) {
    throw "U-Boot build metadata is missing. Run '.\setup-uboot.ps1 -Force' to rebuild."
}
$ubootBuildInfo = Get-Content -LiteralPath $ubootBuildInfoPath -Raw | ConvertFrom-Json
if ($ubootBuildInfo.ubootVersion -ne 'v2025.01' -or
    $ubootBuildInfo.ubootCommit -ne '6d41f0a39d6423c8e57e92ebbe9f8c0333a63f72' -or
    $ubootBuildInfo.defconfig -ne 'qemu-riscv64_smode_defconfig') {
    throw 'U-Boot was not built from the pinned v2025.01 source and S-mode configuration.'
}
$actualUbootElfSha256 = (Get-FileHash -LiteralPath $ubootElf -Algorithm SHA256).Hash.ToLowerInvariant()
if ($ubootBuildInfo.elfSha256 -ne $actualUbootElfSha256) {
    throw "U-Boot ELF checksum does not match its build metadata. Run '.\setup-uboot.ps1 -Force' to rebuild."
}

New-Item -ItemType Directory -Force -Path $artifactDir | Out-Null
$arguments = "-machine virt -cpu rv64 -smp 1 -m 256M -bios `"$firmwareBin`" " +
    "-kernel `"$ubootElf`" -display none -serial stdio -monitor none"

$startInfo = New-Object System.Diagnostics.ProcessStartInfo
$startInfo.FileName = $qemuExe
$startInfo.Arguments = $arguments
$startInfo.UseShellExecute = $false
$startInfo.CreateNoWindow = $true
$startInfo.RedirectStandardInput = $true
$startInfo.RedirectStandardOutput = $true
$startInfo.RedirectStandardError = $true

Write-Host "Testing the OpenSBI -> U-Boot chain for up to $TimeoutSeconds seconds..."
$qemuProcess = New-Object System.Diagnostics.Process
$qemuProcess.StartInfo = $startInfo
if (-not $qemuProcess.Start()) { throw 'QEMU process could not be started.' }
$stdoutTask = $qemuProcess.StandardOutput.ReadToEndAsync()
$stderrTask = $qemuProcess.StandardError.ReadToEndAsync()

try {
    Start-Sleep -Seconds 3
    if (-not $qemuProcess.HasExited) {
        $qemuProcess.StandardInput.WriteLine()
        $qemuProcess.StandardInput.Flush()
    }
    $remainingMilliseconds = [Math]::Max(1000, ($TimeoutSeconds - 3) * 1000)
    if (-not $qemuProcess.WaitForExit($remainingMilliseconds)) {
        $qemuProcess.Kill()
        $qemuProcess.WaitForExit()
    }
}
finally {
    if (-not $qemuProcess.HasExited) { $qemuProcess.Kill() }
}

$stdout = $stdoutTask.Result
$stderr = $stderrTask.Result
Set-Content -LiteralPath $stdoutLog -Value $stdout -Encoding UTF8
Set-Content -LiteralPath $stderrLog -Value $stderr -Encoding UTF8
$output = @($stdout, $stderr) -join "`n"
$output.TrimEnd() | Write-Host

if ($output -notmatch 'OpenSBI v1\.8(?:\.1)?') {
    throw "The custom OpenSBI v1.8 banner was not detected. Inspect logs in '$artifactDir'."
}
if ($output -notmatch 'Domain0 Next Address\s+: 0x0000000080200000') {
    throw 'OpenSBI did not hand off to the expected U-Boot address 0x80200000.'
}
if ($output -notmatch 'Domain0 Next Mode\s+: S-mode') {
    throw 'OpenSBI did not report an S-mode handoff.'
}
if ($output -notmatch 'U-Boot 2025\.01' -or $output -notmatch '(?m)^=>') {
    throw "The U-Boot prompt was not detected. Inspect logs in '$artifactDir'."
}

Write-Host 'PASS: OpenSBI handed off to U-Boot in S-mode.' -ForegroundColor Green
