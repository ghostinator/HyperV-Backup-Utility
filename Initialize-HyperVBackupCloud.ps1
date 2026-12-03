#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$InstallDirectory = $PSScriptRoot,
    [switch]$InstallDependencies,
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Pin the upstream file so an unattended installation does not silently change behavior.
$upstreamCommit = 'c01f55b456c1ce634535445f453dd23f8a4f66c7'
$upstreamUrl = "https://raw.githubusercontent.com/Digressive/HyperV-Backup-Utility/$upstreamCommit/Hyper-V-Backup.ps1"
$upstreamLicenseUrl = "https://raw.githubusercontent.com/Digressive/HyperV-Backup-Utility/$upstreamCommit/LICENSE"

if (-not (Test-Path -LiteralPath $InstallDirectory)) {
    New-Item -Path $InstallDirectory -ItemType Directory -Force | Out-Null
}
$InstallDirectory = (Resolve-Path -LiteralPath $InstallDirectory).Path
$upstreamTarget = Join-Path $InstallDirectory 'Hyper-V-Backup.ps1'
$upstreamLicenseTarget = Join-Path $InstallDirectory 'UPSTREAM-LICENSE'

function Find-DependencyExecutable {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('7-Zip', 'rclone')]
        [string]$Name
    )

    if ($Name -eq '7-Zip') {
        $candidates = @(
            (Join-Path $env:ProgramFiles '7-Zip\7z.exe'),
            $(if (${env:ProgramFiles(x86)}) { Join-Path ${env:ProgramFiles(x86)} '7-Zip\7z.exe' })
        ) | Where-Object { $_ }
    }
    else {
        $command = Get-Command rclone.exe -ErrorAction SilentlyContinue
        if ($command) { return $command.Source }

        $candidates = @(
            $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\rclone.exe' }),
            $(if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'WinGet\Links\rclone.exe' }),
            $(if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'rclone\rclone.exe' })
        ) | Where-Object { $_ }

        $packageRoots = @(
            $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages' }),
            $(if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'WinGet\Packages' })
        ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) }
        foreach ($packageRoot in $packageRoots) {
            $packageExecutable = Get-ChildItem -Path (Join-Path $packageRoot 'Rclone.Rclone_*') -Filter 'rclone.exe' -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($packageExecutable) { return $packageExecutable.FullName }
        }
    }

    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return $candidate
        }
    }
    return $null
}

function Install-WingetDependency {
    param(
        [Parameter(Mandatory = $true)][string]$PackageId,
        [Parameter(Mandatory = $true)][string]$DisplayName
    )

    $existing = Find-DependencyExecutable -Name $DisplayName
    if ($existing) {
        Write-Host "$DisplayName is already available: $existing" -ForegroundColor Green
        return
    }

    Write-Host "Installing $DisplayName from the winget community source..."
    Write-Host "Command: winget install --id $PackageId --exact --source winget ..." -ForegroundColor DarkGray

    # Always select the community repository explicitly. Without --source,
    # WinGet may query msstore first; a broken Store certificate or source must
    # not prevent installation of packages that live in the winget repository.
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        # Native tools can write ordinary status text to stderr. Do not let the
        # script-level Stop preference hide winget's output or exit code.
        $ErrorActionPreference = 'Continue'
        $wingetOutput = @(& $script:WingetPath install `
            --id $PackageId `
            --exact `
            --source winget `
            --accept-package-agreements `
            --accept-source-agreements `
            --silent 2>&1)
        $wingetExitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    $wingetOutput | ForEach-Object { Write-Host $_ }

    $installed = Find-DependencyExecutable -Name $DisplayName
    if ($installed) {
        if ($wingetExitCode -ne 0) {
            Write-Warning "winget returned exit $wingetExitCode, but $DisplayName is available at '$installed'. Continuing."
        }
        else {
            Write-Host "$DisplayName installed successfully: $installed" -ForegroundColor Green
        }
        return
    }

    if ($wingetExitCode -eq 0) {
        Write-Warning "$DisplayName installation reported success, but its executable was not visible to this PowerShell process yet. Continuing; open a new shell or browse to the executable in the GUI if it is not detected automatically."
        return
    }

    $unsignedExit = [uint32]($wingetExitCode -band 0xffffffffL)
    $hexExit = '0x{0:X8}' -f $unsignedExit
    throw @"
winget could not install $DisplayName from the 'winget' source.
Exit code: $wingetExitCode ($hexExit)
The Microsoft Store source was not used. Review the winget output above, or install $DisplayName manually and rerun initialization without -InstallDependencies.
"@
}

if ($InstallDependencies) {
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $winget) { throw 'winget.exe is required for -InstallDependencies. Install 7-Zip and rclone manually, or install winget.' }
    $script:WingetPath = $winget.Source

    Install-WingetDependency -PackageId '7zip.7zip' -DisplayName '7-Zip'
    Install-WingetDependency -PackageId 'Rclone.Rclone' -DisplayName 'rclone'
}

if ((Test-Path -LiteralPath $upstreamTarget) -and -not $Force) {
    Write-Host "Keeping existing upstream script: $upstreamTarget"
}
else {
    Write-Host "Downloading pinned upstream script from commit $upstreamCommit..."
    Invoke-WebRequest -Uri $upstreamUrl -OutFile $upstreamTarget -UseBasicParsing
}

# The upstream script reports the complete -SzOptions string. Because this
# companion passes the 7-Zip password in that string, redact it before use.
$upstreamSource = Get-Content -LiteralPath $upstreamTarget -Raw
$unsafeLogLine = 'Write-Log -Type Conf -Evt "7-zip Options: $SzSwitches."'
$safeLogLine = 'Write-Log -Type Conf -Evt "7-zip Options: Configured (password redacted)."'
if ($upstreamSource.Contains($unsafeLogLine)) {
    $upstreamSource = $upstreamSource.Replace($unsafeLogLine, $safeLogLine)
    Set-Content -LiteralPath $upstreamTarget -Value $upstreamSource -Encoding UTF8
    Write-Host 'Applied security patch: redacted the 7-Zip password from upstream configuration logging.'
}
elseif (-not $upstreamSource.Contains($safeLogLine)) {
    throw 'The upstream script did not contain the expected logging statement. Refusing to continue without confirming password redaction.'
}

if ((-not (Test-Path -LiteralPath $upstreamLicenseTarget)) -or $Force) {
    Invoke-WebRequest -Uri $upstreamLicenseUrl -OutFile $upstreamLicenseTarget -UseBasicParsing
    Write-Host "Saved the upstream license: $upstreamLicenseTarget"
}

foreach ($name in @('Hyper-V-Backup.ps1', 'HyperV-Backup-Cloud-GUI.ps1', 'Invoke-HyperVBackupCloud.ps1')) {
    $path = Join-Path $InstallDirectory $name
    if (Test-Path -LiteralPath $path) { Unblock-File -LiteralPath $path -ErrorAction SilentlyContinue }
}

Write-Host ''
Write-Host 'Initialization complete.' -ForegroundColor Green
Write-Host "Upstream backup script: $upstreamTarget"
Write-Host "Next: run 'rclone config', create a OneDrive remote, then launch HyperV-Backup-Cloud-GUI.ps1 as administrator."
