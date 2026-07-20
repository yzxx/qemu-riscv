[CmdletBinding()]
param(
    [string]$Distribution
)

$ErrorActionPreference = 'Stop'

function Convert-WslText {
    param([AllowEmptyCollection()][object[]]$Output)

    return (@($Output) -join "`n").Replace("`0", '').Trim()
}

function Invoke-WslProbe {
    param(
        [Parameter(Mandatory)][string]$Distro,
        [Parameter(Mandatory)][ValidateSet('OsRelease', 'Kernel', 'Home')][string]$Operation
    )

    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        switch ($Operation) {
            'OsRelease' { $output = & wsl.exe -d $Distro -- cat /etc/os-release 2>$null }
            'Kernel' { $output = & wsl.exe -d $Distro -- uname -r 2>$null }
            'Home' { $output = & wsl.exe -d $Distro -- printenv HOME 2>$null }
        }
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousPreference
    }
    if ($exitCode -ne 0) {
        throw "WSL probe '$Operation' failed in distribution '$Distro' with exit code $exitCode."
    }
    return Convert-WslText $output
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
        $osRelease = Invoke-WslProbe -Distro $candidate -Operation OsRelease
        $kernel = Invoke-WslProbe -Distro $candidate -Operation Kernel
        $id = if ($osRelease -match '(?m)^ID=\"?([^\"\r\n]+)\"?$') { $Matches[1] } else { '' }
        $versionId = if ($osRelease -match '(?m)^VERSION_ID=\"?([^\"\r\n]+)\"?$') { $Matches[1] } else { '' }
        Write-Verbose "WSL candidate '$candidate': ID='$id', VERSION_ID='$versionId', KERNEL='$kernel'"
        if ($id -eq 'ubuntu' -and $versionId -eq '22.04' -and
            $kernel -match '(?i)microsoft.*wsl2') {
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

$linuxHome = Invoke-WslProbe -Distro $selected -Operation Home
if (-not $linuxHome) {
    throw "Could not determine the Linux home directory in '$selected'."
}
$fullRepoPath = [IO.Path]::GetFullPath($PSScriptRoot)
if ($fullRepoPath -notmatch '^([A-Za-z]):\\(.*)$') {
    throw "Could not translate the current repository path for WSL: $fullRepoPath"
}
$linuxRepoSource = '/mnt/' + $Matches[1].ToLowerInvariant() + '/' + $Matches[2].Replace('\', '/')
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
Write-Host 'Open the Linux checkout from Windows with VS Code Remote - WSL:'
Write-Host "  code --remote wsl+$selected '$linuxHome/src/qemu-riscv'"
