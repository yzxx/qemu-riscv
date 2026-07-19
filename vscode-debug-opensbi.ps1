[CmdletBinding()]
param(
    [switch]$Stop,

    [ValidateRange(1, 65535)]
    [int]$GdbPort = 1234,

    [ValidateRange(1, 256)]
    [int]$HartCount = 1,

    [ValidateRange(16, 1048576)]
    [int]$MemoryMiB = 128
)

$ErrorActionPreference = 'Stop'
$repoRoot = $PSScriptRoot
$qemuExe = Join-Path $repoRoot '.tools\qemu\qemu-system-riscv64.exe'
$firmwareBin = Join-Path $repoRoot '.tools\opensbi\fw_dynamic.bin'
$artifactDir = Join-Path $repoRoot 'artifacts'
$pidFile = Join-Path $artifactDir 'opensbi-vscode-qemu.pid'
$serialLog = Join-Path $artifactDir 'opensbi-vscode-serial.log'
$qemuLog = Join-Path $artifactDir 'opensbi-vscode-qemu.log'

function Stop-DebugQemu {
    if (-not (Test-Path -LiteralPath $pidFile)) {
        Write-Host 'No VS Code OpenSBI QEMU process is recorded.'
        return
    }

    $recordedPidText = (Get-Content -LiteralPath $pidFile -Raw).Trim()
    $recordedPid = 0
    if (-not [int]::TryParse($recordedPidText, [ref]$recordedPid)) {
        Remove-Item -LiteralPath $pidFile -Force
        throw "Invalid QEMU PID file: $pidFile"
    }

    $process = Get-Process -Id $recordedPid -ErrorAction SilentlyContinue
    if ($null -ne $process) {
        $expectedQemu = [IO.Path]::GetFullPath($qemuExe)
        $actualQemu = [IO.Path]::GetFullPath($process.Path)
        if (-not $actualQemu.Equals($expectedQemu, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to stop PID $recordedPid because it is not the project QEMU process."
        }
        Stop-Process -Id $recordedPid -Force
        Wait-Process -Id $recordedPid -Timeout 5 -ErrorAction SilentlyContinue
        Write-Host "Stopped OpenSBI QEMU process $recordedPid."
    }
    Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
}

if ($Stop) {
    Stop-DebugQemu
    exit 0
}

if (-not (Test-Path -LiteralPath $qemuExe)) {
    throw "QEMU is not installed. Run '.\setup.ps1' first."
}
if (-not (Test-Path -LiteralPath $firmwareBin)) {
    throw "OpenSBI firmware is not built. Run '.\setup-opensbi.ps1' first."
}

New-Item -ItemType Directory -Force -Path $artifactDir | Out-Null
if (Test-Path -LiteralPath $pidFile) {
    Stop-DebugQemu
}
$portInUse = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() |
    Where-Object Port -eq $GdbPort
if ($portInUse) {
    throw "TCP port $GdbPort is already in use."
}
Remove-Item -LiteralPath $serialLog, $qemuLog -Force -ErrorAction SilentlyContinue

$arguments = "-machine virt -cpu rv64 -smp $HartCount -m ${MemoryMiB}M " +
    "-bios `"$firmwareBin`" -S -gdb tcp:127.0.0.1:$GdbPort " +
    "-display none -chardev stdio,id=serial0,signal=off,logfile=`"$serialLog`" " +
    '-serial chardev:serial0 -monitor none'
$startInfo = New-Object System.Diagnostics.ProcessStartInfo
$startInfo.FileName = $qemuExe
$startInfo.Arguments = $arguments
$startInfo.UseShellExecute = $false
$startInfo.CreateNoWindow = $false
$startInfo.RedirectStandardError = $true
$qemuProcess = New-Object System.Diagnostics.Process
$qemuProcess.StartInfo = $startInfo

Write-Host "Starting OpenSBI QEMU GDB server on 127.0.0.1:$GdbPort..."
if (-not $qemuProcess.Start()) { throw 'QEMU process could not be started.' }
$qemuProcess.Id | Set-Content -LiteralPath $pidFile -Encoding ASCII
$stderrTask = $qemuProcess.StandardError.ReadToEndAsync()

try {
    Start-Sleep -Milliseconds 750
    if ($qemuProcess.HasExited) {
        Write-Host "OPENSBI_QEMU_ERROR: ${qemuLog}:1: QEMU exited before GDB connected."
        throw "QEMU exited before GDB connected: $($stderrTask.Result)"
    }
    Write-Host "OpenSBI GDB server ready on 127.0.0.1:$GdbPort"
    $qemuProcess.WaitForExit()
}
finally {
    if (-not $qemuProcess.HasExited) {
        $qemuProcess.Kill()
        $qemuProcess.WaitForExit()
    }
    $stderrTask.Result | Set-Content -LiteralPath $qemuLog -Encoding UTF8
    if (Test-Path -LiteralPath $pidFile) {
        $currentPid = (Get-Content -LiteralPath $pidFile -Raw).Trim()
        if ($currentPid -eq "$($qemuProcess.Id)") {
            Remove-Item -LiteralPath $pidFile -Force
        }
    }
}
