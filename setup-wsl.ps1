[CmdletBinding()]
param(
    [string]$Distribution
)

$ErrorActionPreference = 'Stop'

function Invoke-WslText {
    param(
        [Parameter(Mandatory)][string]$Distro,
        [Parameter(Mandatory)][string]$Command
    )

    $output = & wsl.exe -d $Distro -- bash -lc $Command
    if ($LASTEXITCODE -ne 0) {
        throw "WSL command failed in distribution '$Distro'."
    }
    return (@($output) -join "`n").Replace("`0", '').Trim()
}

if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    throw 'WSL is unavailable. Enable WSL2 before using this workflow.'
}

if ($Distribution) {
    $candidates = @($Distribution)
}
else {
    $candidates = @(& wsl.exe --list --quiet) |
        ForEach-Object { ("$_").Replace("`0", '').Trim() } |
        Where-Object { $_ }
}

if ($candidates.Count -eq 0) {
    throw 'No WSL distribution is visible. Start the installed Ubuntu 22.04 distribution once, then retry.'
}

$selected = $null
foreach ($candidate in $candidates) {
    try {
        $identity = Invoke-WslText -Distro $candidate -Command '. /etc/os-release; printf "%s|%s|%s" "$ID" "$VERSION_ID" "$(uname -r)"'
        $parts = $identity.Split('|')
        if ($parts.Count -eq 3 -and $parts[0] -eq 'ubuntu' -and $parts[1] -eq '22.04' -and
            $parts[2] -match '(?i)microsoft.*wsl2') {
            $selected = $candidate
            break
        }
    }
    catch {
        Write-Verbose "Skipping unavailable WSL distribution '$candidate': $($_.Exception.Message)"
    }
}

if (-not $selected) {
    throw 'No Ubuntu 22.04 WSL2 distribution was found. This script does not install or upgrade distributions.'
}

$linuxHome = Invoke-WslText -Distro $selected -Command 'printf "%s" "$HOME"'
$linuxRepoSource = (@(& wsl.exe -d $selected -- wslpath -a $PSScriptRoot) -join "`n").Replace("`0", '').Trim()
if ($LASTEXITCODE -ne 0 -or -not $linuxRepoSource) {
    throw 'Could not translate the current repository path for WSL.'
}
Write-Host "Ubuntu 22.04 WSL2 is ready: $selected" -ForegroundColor Green
Write-Host ''
Write-Host 'Keep the repository in the Linux filesystem (not under /mnt/c):'
Write-Host "  wsl.exe -d $selected"
Write-Host "  mkdir -p '$linuxHome/src'"
Write-Host "  cd '$linuxHome/src'"
Write-Host "  git clone '$linuxRepoSource' qemu-riscv"
Write-Host '  cd qemu-riscv'
Write-Host '  git switch codex/wsl2-native'
Write-Host '  git remote set-url origin https://github.com/yzxx/qemu-riscv.git'
Write-Host '  ./wsl/setup.sh'
Write-Host ''
Write-Host 'Then open that Linux checkout with VS Code Remote - WSL: code .'
