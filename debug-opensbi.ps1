[CmdletBinding()]
param(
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
$firmwareElf = Join-Path $repoRoot '.tools\opensbi\fw_dynamic.elf'
$firmwareElfGdb = $firmwareElf.Replace('\', '/')
$gdbExe = Join-Path $repoRoot '.tools\msys64\ucrt64\bin\gdb-multiarch.exe'
$artifactDir = Join-Path $repoRoot 'artifacts'
$serialLog = Join-Path $artifactDir 'opensbi-debug-serial.log'
$qemuErrorLog = Join-Path $artifactDir 'opensbi-debug-qemu.log'

if (-not (Test-Path -LiteralPath $qemuExe)) {
    throw "QEMU is not installed. Run '.\setup.ps1' first."
}
if (-not (Test-Path -LiteralPath $firmwareBin) -or
    -not (Test-Path -LiteralPath $firmwareElf)) {
    throw "OpenSBI debug artifacts are missing. Run '.\setup-opensbi.ps1' first."
}
if (-not (Test-Path -LiteralPath $gdbExe)) {
    throw "Multiarch GDB is missing. Run '.\setup-opensbi.ps1' to install it."
}

New-Item -ItemType Directory -Force -Path $artifactDir | Out-Null
Remove-Item -LiteralPath $serialLog, $qemuErrorLog -Force -ErrorAction SilentlyContinue

$qemuArguments = "-machine virt -cpu rv64 -smp $HartCount -m ${MemoryMiB}M " +
    "-bios `"$firmwareBin`" -S -gdb tcp:127.0.0.1:$GdbPort " +
    "-display none -serial file:`"$serialLog`" -monitor none"
$startInfo = New-Object System.Diagnostics.ProcessStartInfo
$startInfo.FileName = $qemuExe
$startInfo.Arguments = $qemuArguments
$startInfo.UseShellExecute = $false
$startInfo.CreateNoWindow = $true
$startInfo.RedirectStandardError = $true
$qemuProcess = New-Object System.Diagnostics.Process
$qemuProcess.StartInfo = $startInfo
$gdbExitCode = $null

Write-Host "Starting QEMU paused at reset; GDB server: 127.0.0.1:$GdbPort"
if (-not $qemuProcess.Start()) { throw 'QEMU process could not be started.' }
$stderrTask = $qemuProcess.StandardError.ReadToEndAsync()

try {
    Start-Sleep -Milliseconds 750
    if ($qemuProcess.HasExited) {
        throw "QEMU exited before GDB connected: $($stderrTask.Result)"
    }

    Write-Host 'GDB will continue from the reset vector and stop at OpenSBI _start.'
    Write-Host 'Use si for one instruction, ni for next instruction, c to continue, and q to quit.'
    & $gdbExe -q `
        -ex 'set confirm off' `
        -ex 'set architecture riscv:rv64' `
        -ex "target remote 127.0.0.1:$GdbPort" `
        -ex "add-symbol-file `"$firmwareElfGdb`" 0x80000000" `
        -ex 'break *_start' `
        -ex 'display/i $pc' `
        -ex 'continue'
    $gdbExitCode = $LASTEXITCODE
}
finally {
    if (-not $qemuProcess.HasExited) {
        $qemuProcess.Kill()
        $qemuProcess.WaitForExit()
    }
    $stderrTask.Result | Set-Content -LiteralPath $qemuErrorLog -Encoding UTF8
    Write-Host "QEMU stopped. Serial log: $serialLog"
}
if ($null -ne $gdbExitCode -and $gdbExitCode -ne 0) {
    throw "GDB exited with code $gdbExitCode."
}
