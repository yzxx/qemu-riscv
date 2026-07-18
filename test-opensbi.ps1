[CmdletBinding()]
param(
    [ValidateRange(1, 30)]
    [int]$TimeoutSeconds = 5
)

$ErrorActionPreference = 'Stop'
$repoRoot = $PSScriptRoot
$qemuDir = Join-Path $repoRoot '.tools\qemu'
$qemuExe = Join-Path $qemuDir 'qemu-system-riscv64.exe'
$artifactDir = Join-Path $repoRoot 'artifacts'
$stdoutLog = Join-Path $artifactDir 'opensbi-stdout.log'
$stderrLog = Join-Path $artifactDir 'opensbi-stderr.log'

if (-not (Test-Path -LiteralPath $qemuExe)) {
    throw "QEMU is not installed. Run '.\setup.ps1' first."
}

New-Item -ItemType Directory -Force -Path $artifactDir | Out-Null
Remove-Item -LiteralPath $stdoutLog, $stderrLog -Force -ErrorAction SilentlyContinue

$arguments = '-machine virt -cpu rv64 -smp 1 -m 128M -bios default ' +
    '-display none -serial stdio -monitor none'

Write-Host "Booting OpenSBI for up to $TimeoutSeconds seconds..."
$startInfo = New-Object System.Diagnostics.ProcessStartInfo
$startInfo.FileName = $qemuExe
$startInfo.Arguments = $arguments
$startInfo.UseShellExecute = $false
$startInfo.CreateNoWindow = $true
$startInfo.RedirectStandardOutput = $true
$startInfo.RedirectStandardError = $true

$qemuProcess = New-Object System.Diagnostics.Process
$qemuProcess.StartInfo = $startInfo
if (-not $qemuProcess.Start()) {
    throw 'QEMU process could not be started.'
}
$stdoutTask = $qemuProcess.StandardOutput.ReadToEndAsync()
$stderrTask = $qemuProcess.StandardError.ReadToEndAsync()

try {
    if (-not $qemuProcess.WaitForExit($TimeoutSeconds * 1000)) {
        $qemuProcess.Kill()
        $qemuProcess.WaitForExit()
    }
}
finally {
    if (-not $qemuProcess.HasExited) {
        $qemuProcess.Kill()
    }
}

$stdout = $stdoutTask.Result
$stderr = $stderrTask.Result
Set-Content -LiteralPath $stdoutLog -Value $stdout -Encoding UTF8
Set-Content -LiteralPath $stderrLog -Value $stderr -Encoding UTF8
$output = @($stdout, $stderr) -join "`n"

$output.TrimEnd() | Write-Host
if ($output -notmatch 'OpenSBI') {
    throw "OpenSBI banner was not detected. Inspect logs in '$artifactDir'."
}

Write-Host 'PASS: QEMU started the RISC-V virt machine and executed OpenSBI.' -ForegroundColor Green
