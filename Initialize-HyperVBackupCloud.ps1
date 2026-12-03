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

if ($InstallDependencies) {
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $winget) { throw 'winget.exe is required for -InstallDependencies. Install 7-Zip and rclone manually, or install winget.' }

    Write-Host 'Installing/updating 7-Zip...'
    & $winget.Source install --id 7zip.7zip --exact --accept-package-agreements --accept-source-agreements --silent
    if ($LASTEXITCODE -ne 0) { throw "winget failed to install 7-Zip (exit $LASTEXITCODE)." }

    Write-Host 'Installing/updating rclone...'
    & $winget.Source install --id Rclone.Rclone --exact --accept-package-agreements --accept-source-agreements --silent
    if ($LASTEXITCODE -ne 0) { throw "winget failed to install rclone (exit $LASTEXITCODE)." }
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
