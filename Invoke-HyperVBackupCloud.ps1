#requires -Version 5.1
<#
.SYNOPSIS
Runs Digressive's Hyper-V Backup Utility, creates AES-256 encrypted 7z archives,
and uploads verified archives to an rclone destination such as OneDrive.

.DESCRIPTION
This companion runner intentionally leaves the upstream backup script unchanged.
Configuration and the archive password are read from a JSON file. The password is
stored using Windows DPAPI (ConvertFrom-SecureString) and can only be decrypted by
the same Windows account on the same computer.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$ConfigPath,

    [switch]$ValidateOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$vmListPath = $null
$password = $null

function Write-Status {
    param(
        [ValidateSet('INFO', 'SUCCESS', 'WARNING', 'ERROR')]
        [string]$Level,
        [string]$Message
    )

    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    Write-Output ("{0} [{1}] {2}" -f $timestamp, $Level, $Message)
}

function Get-FullPath {
    param([string]$Path, [string]$BasePath)

    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    if ([System.IO.Path]::IsPathRooted($Path)) {
        return [System.IO.Path]::GetFullPath($Path)
    }
    return [System.IO.Path]::GetFullPath((Join-Path $BasePath $Path))
}

function Get-RequiredString {
    param($Value, [string]$Name)

    if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) {
        throw "Configuration value '$Name' is required."
    }
    return [string]$Value
}

function Get-PlainTextPassword {
    param([string]$EncryptedValue)

    $secure = ConvertTo-SecureString -String (Get-RequiredString $EncryptedValue 'Encryption.PasswordDpapi')
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
}

function Invoke-Rclone {
    param(
        [string]$ExePath,
        [string[]]$Arguments,
        [string]$Operation
    )

    Write-Status INFO ("rclone {0}" -f $Operation)
    & $ExePath @Arguments 2>&1 | ForEach-Object { Write-Status INFO ("rclone: {0}" -f $_) }
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "rclone $Operation failed with exit code $exitCode."
    }
}

function Get-FileSnapshot {
    param([string]$Directory)

    $snapshot = @{}
    if (Test-Path -LiteralPath $Directory -PathType Container) {
        Get-ChildItem -LiteralPath $Directory -File -ErrorAction SilentlyContinue | ForEach-Object {
            $snapshot[$_.FullName.ToLowerInvariant()] = '{0}|{1}' -f $_.Length, $_.LastWriteTimeUtc.Ticks
        }
    }
    return $snapshot
}

function Get-NewArchiveFiles {
    param(
        [string]$Directory,
        [hashtable]$Before,
        [datetime]$StartedUtc
    )

    $files = Get-ChildItem -LiteralPath $Directory -File -ErrorAction Stop |
        Where-Object {
            $_.Name -match '\.7z(?:\.\d{3})?$' -and
            (
                -not $Before.ContainsKey($_.FullName.ToLowerInvariant()) -or
                $Before[$_.FullName.ToLowerInvariant()] -ne ('{0}|{1}' -f $_.Length, $_.LastWriteTimeUtc.Ticks) -or
                $_.LastWriteTimeUtc -ge $StartedUtc.AddSeconds(-2)
            )
        } |
        Sort-Object Name

    return @($files)
}

function Test-ArchiveSet {
    param(
        [string]$SevenZipPath,
        [System.IO.FileInfo[]]$ArchiveFiles,
        [string]$Password
    )

    # A split 7z archive is tested from its .001 volume; a normal archive from .7z.
    $entryFiles = @($ArchiveFiles | Where-Object { $_.Name -match '\.7z$|\.7z\.001$' })
    if ($entryFiles.Count -eq 0) {
        throw 'No complete 7z archive entry file (.7z or .7z.001) was produced.'
    }

    foreach ($entry in $entryFiles) {
        Write-Status INFO ("Verifying encrypted archive {0}" -f $entry.Name)
        & $SevenZipPath 't' '-bso0' '-bsp0' ("-p{0}" -f $Password) '--' $entry.FullName 2>&1 |
            ForEach-Object { Write-Status INFO ("7-Zip: {0}" -f $_) }
        if ($LASTEXITCODE -ne 0) {
            throw "7-Zip verification failed for '$($entry.FullName)'."
        }
    }
}

function Resolve-VmNames {
    param($Selection)

    $allVms = @(Get-VM -ErrorAction Stop)
    $mode = if ($null -eq $Selection.Mode) { 'Running' } else { [string]$Selection.Mode }

    switch ($mode) {
        'All'      { $names = @($allVms | Select-Object -ExpandProperty Name) }
        'Running'  { $names = @($allVms | Where-Object State -eq 'Running' | Select-Object -ExpandProperty Name) }
        'Prefix'   {
            $prefix = Get-RequiredString $Selection.Prefix 'Selection.Prefix'
            $names = @($allVms | Where-Object { $_.Name.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -ExpandProperty Name)
        }
        'Selected' {
            $names = @($Selection.VmNames | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $known = @($allVms | Select-Object -ExpandProperty Name)
            $missing = @($names | Where-Object { $_ -notin $known })
            if ($missing.Count -gt 0) {
                throw "The following configured VMs were not found: $($missing -join ', ')"
            }
        }
        default { throw "Unsupported Selection.Mode '$mode'. Use Running, All, Prefix, or Selected." }
    }

    $names = @($names | Sort-Object -Unique)
    if ($names.Count -eq 0) {
        throw "VM selection mode '$mode' did not select any virtual machines."
    }
    return $names
}

try {
    $resolvedConfigPath = (Resolve-Path -LiteralPath $ConfigPath).Path
    $configBase = Split-Path -Parent $resolvedConfigPath
    $config = Get-Content -LiteralPath $resolvedConfigPath -Raw | ConvertFrom-Json

    if ($env:OS -ne 'Windows_NT') {
        throw 'This runner must execute on the Windows Hyper-V host.'
    }

    $upstreamScript = Get-FullPath (Get-RequiredString $config.UpstreamScript 'UpstreamScript') $configBase
    $backupTo = Get-FullPath (Get-RequiredString $config.BackupTo 'BackupTo') $configBase
    $workDir = Get-FullPath (Get-RequiredString $config.WorkDir 'WorkDir') $configBase
    $logDir = Get-FullPath (Get-RequiredString $config.LogDir 'LogDir') $configBase
    $sevenZipPath = Get-FullPath (Get-RequiredString $config.Encryption.SevenZipPath 'Encryption.SevenZipPath') $configBase
    $rclonePath = Get-FullPath (Get-RequiredString $config.Rclone.ExePath 'Rclone.ExePath') $configBase
    $rcloneDestination = (Get-RequiredString $config.Rclone.Destination 'Rclone.Destination').TrimEnd('/')
    $rcloneConfigPath = Get-FullPath ([string]$config.Rclone.ConfigPath) $configBase

    foreach ($file in @($upstreamScript, $sevenZipPath, $rclonePath)) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
            throw "Required file was not found: $file"
        }
    }
    $expectedSevenZipPath = Join-Path $env:ProgramFiles '7-Zip\7z.exe'
    if (-not $sevenZipPath.Equals($expectedSevenZipPath, [StringComparison]::OrdinalIgnoreCase)) {
        throw "The upstream utility detects 7-Zip only at '$expectedSevenZipPath'. Install 7-Zip there and select that executable."
    }
    $upstreamSource = Get-Content -LiteralPath $upstreamScript -Raw
    if ($upstreamSource.Contains('Write-Log -Type Conf -Evt "7-zip Options: $SzSwitches."')) {
        throw 'The upstream script would write the archive password to its log. Run Initialize-HyperVBackupCloud.ps1 to apply the required redaction patch.'
    }
    if ($rcloneDestination -notmatch '^[^:]+:.*$') {
        throw "Rclone.Destination must use rclone syntax, for example 'onedrive:HyperV-Backups/HOST01'."
    }
    if ($rcloneConfigPath -and -not (Test-Path -LiteralPath $rcloneConfigPath -PathType Leaf)) {
        throw "The configured rclone config file was not found: $rcloneConfigPath"
    }

    foreach ($directory in @($backupTo, $workDir, $logDir)) {
        if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
            New-Item -Path $directory -ItemType Directory -Force | Out-Null
        }
    }

    Import-Module Hyper-V -ErrorAction Stop
    $vmNames = @(Resolve-VmNames $config.Selection)
    Write-Status INFO ("Selected {0} VM(s): {1}" -f $vmNames.Count, ($vmNames -join ', '))

    if ($config.Backup.OptimiseVHD -and -not $config.Backup.NoPerms) {
        throw 'Backup.OptimiseVHD requires Backup.NoPerms.'
    }
    if ($config.Backup.NoPerms -and -not [string]::IsNullOrWhiteSpace([string]$config.Backup.CaptureState)) {
        throw 'Backup.CaptureState cannot be used with Backup.NoPerms.'
    }

    # Verify that rclone can access the configured destination before starting a long backup.
    $commonRcloneArgs = @('--retries', '3', '--low-level-retries', '10')
    if ($rcloneConfigPath) { $commonRcloneArgs += @('--config', $rcloneConfigPath) }
    Invoke-Rclone -ExePath $rclonePath -Operation 'destination creation/preflight' -Arguments (@('mkdir', $rcloneDestination) + $commonRcloneArgs)
    Invoke-Rclone -ExePath $rclonePath -Operation 'destination listing preflight' -Arguments (@('lsd', $rcloneDestination, '--max-depth', '1') + $commonRcloneArgs)

    $password = Get-PlainTextPassword ([string]$config.Encryption.PasswordDpapi)
    if ($password.Length -lt 12) {
        throw 'The archive password must be at least 12 characters.'
    }
    if ($password.Contains(',')) {
        throw 'The archive password cannot contain a comma because the upstream utility uses commas to separate 7-Zip options.'
    }

    $compressionLevel = if ($null -eq $config.Encryption.CompressionLevel) { 7 } else { [int]$config.Encryption.CompressionLevel }
    if ($compressionLevel -lt 0 -or $compressionLevel -gt 9) {
        throw 'Encryption.CompressionLevel must be between 0 and 9.'
    }
    $splitVolumeGb = if ($null -eq $config.Encryption.SplitVolumeGB) { 0 } else { [int]$config.Encryption.SplitVolumeGB }
    if ($splitVolumeGb -lt 0) { throw 'Encryption.SplitVolumeGB cannot be negative.' }

    Write-Status SUCCESS 'Configuration and dependency checks passed.'
    if ($ValidateOnly) { return }

    $vmListPath = Join-Path $env:TEMP ("HyperVBackupCloud-{0}.txt" -f [guid]::NewGuid().ToString('N'))
    $vmNames | Set-Content -LiteralPath $vmListPath -Encoding UTF8

    $archiveOptions = @('-t7z', "-mx=$compressionLevel", '-m0=lzma2', '-mhe=on', '-mmt=on', "-p$password")
    if ($splitVolumeGb -gt 0) { $archiveOptions += "-v${splitVolumeGb}g" }

    $backupArguments = @{
        BackupTo = $backupTo
        Wd = $workDir
        List = $vmListPath
        L = $logDir
        Compress = $true
        Sz = $true
        SzOptions = ($archiveOptions -join ',')
        NoBanner = $true
    }

    if ($null -ne $config.KeepDays -and [int]$config.KeepDays -gt 0) { $backupArguments.Keep = [int]$config.KeepDays }
    if ($config.Backup.NoPerms) { $backupArguments.NoPerms = $true }
    if ($config.Backup.LowDisk) { $backupArguments.LowDisk = $true }
    if ($config.Backup.OptimiseVHD) { $backupArguments.OptimiseVHD = $true }
    if (-not [string]::IsNullOrWhiteSpace([string]$config.Backup.CaptureState)) {
        $backupArguments.CaptureState = [string]$config.Backup.CaptureState
    }

    $before = Get-FileSnapshot $backupTo
    $startedUtc = [datetime]::UtcNow
    Write-Status INFO 'Starting upstream Hyper-V backup process.'
    & $upstreamScript @backupArguments 2>&1 | ForEach-Object { Write-Status INFO ("Backup: {0}" -f $_) }

    $archives = @(Get-NewArchiveFiles -Directory $backupTo -Before $before -StartedUtc $startedUtc)
    if ($archives.Count -eq 0) {
        throw 'The backup process did not produce any new .7z archive files. Review the backup log for the VM-level error.'
    }

    Test-ArchiveSet -SevenZipPath $sevenZipPath -ArchiveFiles $archives -Password $password

    $remoteRoot = $rcloneDestination
    $transfers = if ($null -eq $config.Rclone.Transfers) { 2 } else { [int]$config.Rclone.Transfers }
    $checkers = if ($null -eq $config.Rclone.Checkers) { 4 } else { [int]$config.Rclone.Checkers }

    foreach ($archive in $archives) {
        $remoteFile = '{0}/{1}' -f $remoteRoot, $archive.Name
        $uploadArgs = @('copyto', $archive.FullName, $remoteFile, '--transfers', [string]$transfers, '--checkers', [string]$checkers, '--stats', '30s', '--stats-one-line') + $commonRcloneArgs
        Invoke-Rclone -ExePath $rclonePath -Operation ("upload of {0}" -f $archive.Name) -Arguments $uploadArgs
    }

    # One-way check verifies every just-created local part exists and matches remotely.
    foreach ($archive in $archives) {
        $checkArgs = @('check', $archive.DirectoryName, $remoteRoot, '--one-way', '--include', ("/{0}" -f $archive.Name), '--checkers', [string]$checkers) + $commonRcloneArgs
        Invoke-Rclone -ExePath $rclonePath -Operation ("verification of {0}" -f $archive.Name) -Arguments $checkArgs
    }

    if ($config.DeleteLocalAfterUpload) {
        foreach ($archive in $archives) {
            Remove-Item -LiteralPath $archive.FullName -Force
            Write-Status INFO ("Deleted verified local archive part {0}" -f $archive.Name)
        }
    }

    Write-Status SUCCESS ("Backup complete. Uploaded and verified {0} archive file(s) at {1}." -f $archives.Count, $remoteRoot)
}
catch {
    Write-Status ERROR $_.Exception.Message
    exit 1
}
finally {
    if ($vmListPath -and (Test-Path -LiteralPath $vmListPath)) {
        Remove-Item -LiteralPath $vmListPath -Force -ErrorAction SilentlyContinue
    }
    $password = $null
}
