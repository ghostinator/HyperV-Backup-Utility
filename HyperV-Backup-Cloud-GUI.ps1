#requires -Version 5.1
<#
.SYNOPSIS
Windows Forms front end for Invoke-HyperVBackupCloud.ps1.
#>
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot 'config.json'))

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Keep direct-launch startup failures visible even when no console remains open.
# The .cmd launcher also preserves the console and reports the process exit code.
trap {
    $startupMessage = "Hyper-V Backup Cloud could not start.`r`n`r`n$($_.Exception.Message)"
    Write-Host $startupMessage -ForegroundColor Red
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        [Windows.Forms.MessageBox]::Show($startupMessage, 'Hyper-V Backup Cloud - Startup error', 'OK', 'Error') | Out-Null
    }
    catch { }
    exit 1
}

# Hyper-V administration requires elevation. Relaunch the GUI as administrator when needed.
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $argLine = '-NoProfile -STA -ExecutionPolicy Bypass -File "{0}" -ConfigPath "{1}"' -f $PSCommandPath, $ConfigPath
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argLine
    exit
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

$script:CurrentProcess = $null
$script:ExistingPasswordDpapi = $null
$runnerPath = Join-Path $PSScriptRoot 'Invoke-HyperVBackupCloud.ps1'

function New-Label {
    param($Parent, [string]$Text, [int]$X, [int]$Y, [int]$Width = 180)
    $control = New-Object Windows.Forms.Label
    $control.Text = $Text
    $control.Location = New-Object Drawing.Point($X, $Y)
    $control.Size = New-Object Drawing.Size($Width, 22)
    $Parent.Controls.Add($control)
    return $control
}

function New-TextBox {
    param($Parent, [int]$X, [int]$Y, [int]$Width = 560, [switch]$Password)
    $control = New-Object Windows.Forms.TextBox
    $control.Location = New-Object Drawing.Point($X, $Y)
    $control.Size = New-Object Drawing.Size($Width, 24)
    if ($Password) { $control.UseSystemPasswordChar = $true }
    $Parent.Controls.Add($control)
    return $control
}

function New-Button {
    param($Parent, [string]$Text, [int]$X, [int]$Y, [int]$Width = 100)
    $control = New-Object Windows.Forms.Button
    $control.Text = $Text
    $control.Location = New-Object Drawing.Point($X, $Y)
    $control.Size = New-Object Drawing.Size($Width, 28)
    $Parent.Controls.Add($control)
    return $control
}

function Select-FileInto {
    param([Windows.Forms.TextBox]$Target, [string]$Filter)
    $dialog = New-Object Windows.Forms.OpenFileDialog
    $dialog.Filter = $Filter
    if ($Target.Text -and (Test-Path -LiteralPath $Target.Text)) {
        $dialog.InitialDirectory = Split-Path -Parent $Target.Text
    }
    if ($dialog.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) { $Target.Text = $dialog.FileName }
}

function Select-FolderInto {
    param([Windows.Forms.TextBox]$Target)
    $dialog = New-Object Windows.Forms.FolderBrowserDialog
    if ($Target.Text -and (Test-Path -LiteralPath $Target.Text -PathType Container)) {
        $dialog.SelectedPath = $Target.Text
    }
    if ($dialog.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) { $Target.Text = $dialog.SelectedPath }
}

$form = New-Object Windows.Forms.Form
$form.Text = 'Hyper-V Backup Cloud'
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Segoe UI', 9)
$form.AutoScaleMode = [Windows.Forms.AutoScaleMode]::Dpi
$form.Size = New-Object Drawing.Size(1100, 800)
$form.MinimumSize = New-Object Drawing.Size(600, 360)
$form.MaximizeBox = $true

# Use a two-row layout so the workflow buttons are outside the tab pages and
# always remain visible. The previous release put them at a fixed Y coordinate
# inside Run and Log, which placed them below the screen at common resolutions
# and DPI settings.
$rootLayout = New-Object Windows.Forms.TableLayoutPanel
$rootLayout.Dock = 'Fill'
$rootLayout.Margin = New-Object Windows.Forms.Padding(0)
$rootLayout.Padding = New-Object Windows.Forms.Padding(0)
$rootLayout.ColumnCount = 1
$rootLayout.RowCount = 2
$rootColumn = New-Object Windows.Forms.ColumnStyle
$rootColumn.SizeType = [Windows.Forms.SizeType]::Percent
$rootColumn.Width = 100
[void]$rootLayout.ColumnStyles.Add($rootColumn)
$contentRow = New-Object Windows.Forms.RowStyle
$contentRow.SizeType = [Windows.Forms.SizeType]::Percent
$contentRow.Height = 100
[void]$rootLayout.RowStyles.Add($contentRow)
$commandRow = New-Object Windows.Forms.RowStyle
$commandRow.SizeType = [Windows.Forms.SizeType]::AutoSize
[void]$rootLayout.RowStyles.Add($commandRow)
$form.Controls.Add($rootLayout)

$tabs = New-Object Windows.Forms.TabControl
$tabs.Dock = 'Fill'
$tabs.Margin = New-Object Windows.Forms.Padding(6, 6, 6, 0)
$rootLayout.Controls.Add($tabs, 0, 0)

$commandPanel = New-Object Windows.Forms.FlowLayoutPanel
$commandPanel.Name = 'PrimaryWorkflowButtons'
$commandPanel.Dock = 'Fill'
$commandPanel.AutoSize = $true
$commandPanel.AutoSizeMode = [Windows.Forms.AutoSizeMode]::GrowAndShrink
$commandPanel.AutoScroll = $true
$commandPanel.WrapContents = $true
$commandPanel.FlowDirection = [Windows.Forms.FlowDirection]::LeftToRight
$commandPanel.Padding = New-Object Windows.Forms.Padding(8, 7, 8, 7)
$commandPanel.Margin = New-Object Windows.Forms.Padding(0)
$commandPanel.BackColor = [Drawing.SystemColors]::Control
$rootLayout.Controls.Add($commandPanel, 0, 1)

$backupTab = New-Object Windows.Forms.TabPage
$backupTab.Text = 'Backup'
$backupTab.AutoScroll = $true
$backupTab.AutoScrollMinSize = New-Object Drawing.Size(980, 650)
$tabs.TabPages.Add($backupTab)

$cloudTab = New-Object Windows.Forms.TabPage
$cloudTab.Text = 'Encryption and OneDrive'
$cloudTab.AutoScroll = $true
$cloudTab.AutoScrollMinSize = New-Object Drawing.Size(980, 560)
$tabs.TabPages.Add($cloudTab)

$runTab = New-Object Windows.Forms.TabPage
$runTab.Text = 'Run and Log'
$runTab.Padding = New-Object Windows.Forms.Padding(10)
$tabs.TabPages.Add($runTab)

# Backup tab
New-Label $backupTab 'Upstream Hyper-V-Backup.ps1' 20 24 210 | Out-Null
$upstreamBox = New-TextBox $backupTab 230 20 610
$upstreamBrowse = New-Button $backupTab 'Browse...' 850 18 100
$upstreamBrowse.Add_Click({ Select-FileInto $upstreamBox 'PowerShell scripts (*.ps1)|*.ps1|All files (*.*)|*.*' })

New-Label $backupTab 'Final local backup folder' 20 64 210 | Out-Null
$backupToBox = New-TextBox $backupTab 230 60 610
$backupToBrowse = New-Button $backupTab 'Browse...' 850 58 100
$backupToBrowse.Add_Click({ Select-FolderInto $backupToBox })

New-Label $backupTab 'Fast local working folder' 20 104 210 | Out-Null
$workDirBox = New-TextBox $backupTab 230 100 610
$workDirBrowse = New-Button $backupTab 'Browse...' 850 98 100
$workDirBrowse.Add_Click({ Select-FolderInto $workDirBox })

New-Label $backupTab 'Log folder' 20 144 210 | Out-Null
$logDirBox = New-TextBox $backupTab 230 140 610
$logDirBrowse = New-Button $backupTab 'Browse...' 850 138 100
$logDirBrowse.Add_Click({ Select-FolderInto $logDirBox })

New-Label $backupTab 'VM selection mode' 20 190 210 | Out-Null
$selectionCombo = New-Object Windows.Forms.ComboBox
$selectionCombo.Location = New-Object Drawing.Point(230, 186)
$selectionCombo.Size = New-Object Drawing.Size(210, 26)
$selectionCombo.DropDownStyle = 'DropDownList'
[void]$selectionCombo.Items.AddRange(@('Running', 'All', 'Prefix', 'Selected'))
$selectionCombo.SelectedItem = 'Running'
$backupTab.Controls.Add($selectionCombo)

New-Label $backupTab 'Prefix (Prefix mode only)' 470 190 180 | Out-Null
$prefixBox = New-TextBox $backupTab 650 186 190
$loadVmsButton = New-Button $backupTab 'Refresh VMs' 850 184 100

$vmList = New-Object Windows.Forms.CheckedListBox
$vmList.Location = New-Object Drawing.Point(230, 230)
$vmList.Size = New-Object Drawing.Size(610, 250)
$vmList.CheckOnClick = $true
$backupTab.Controls.Add($vmList)
New-Label $backupTab 'Virtual machines' 20 234 180 | Out-Null

New-Label $backupTab 'Keep local backups (days)' 20 510 210 | Out-Null
$keepDays = New-Object Windows.Forms.NumericUpDown
$keepDays.Location = New-Object Drawing.Point(230, 506)
$keepDays.Size = New-Object Drawing.Size(100, 25)
$keepDays.Minimum = 0
$keepDays.Maximum = 3650
$keepDays.Value = 14
$backupTab.Controls.Add($keepDays)

$noPermsCheck = New-Object Windows.Forms.CheckBox
$noPermsCheck.Text = 'Use NoPerms mode (saves running VMs while copying)'
$noPermsCheck.Location = New-Object Drawing.Point(360, 506)
$noPermsCheck.Size = New-Object Drawing.Size(370, 25)
$backupTab.Controls.Add($noPermsCheck)

$lowDiskCheck = New-Object Windows.Forms.CheckBox
$lowDiskCheck.Text = 'Low disk mode (remove old backup before new backup)'
$lowDiskCheck.Location = New-Object Drawing.Point(230, 545)
$lowDiskCheck.Size = New-Object Drawing.Size(390, 25)
$backupTab.Controls.Add($lowDiskCheck)

$optimiseCheck = New-Object Windows.Forms.CheckBox
$optimiseCheck.Text = 'Optimize VHD before copy (requires NoPerms)'
$optimiseCheck.Location = New-Object Drawing.Point(620, 545)
$optimiseCheck.Size = New-Object Drawing.Size(320, 25)
$backupTab.Controls.Add($optimiseCheck)

New-Label $backupTab 'Export capture state' 20 590 210 | Out-Null
$captureCombo = New-Object Windows.Forms.ComboBox
$captureCombo.Location = New-Object Drawing.Point(230, 586)
$captureCombo.Size = New-Object Drawing.Size(300, 26)
$captureCombo.DropDownStyle = 'DropDownList'
[void]$captureCombo.Items.AddRange(@('', 'CaptureCrashConsistentState', 'CaptureSavedState', 'CaptureDataConsistentState'))
$captureCombo.SelectedIndex = 0
$backupTab.Controls.Add($captureCombo)

$loadVmsButton.Add_Click({
    try {
        $checked = @($vmList.CheckedItems | ForEach-Object { [string]$_ })
        Import-Module Hyper-V -ErrorAction Stop
        $vmList.Items.Clear()
        foreach ($name in @(Get-VM | Sort-Object Name | Select-Object -ExpandProperty Name)) {
            [void]$vmList.Items.Add($name, ($name -in $checked))
        }
    }
    catch {
        [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Could not load VMs', 'OK', 'Error') | Out-Null
    }
})

# Cloud and encryption tab
New-Label $cloudTab '7-Zip executable' 20 24 210 | Out-Null
$sevenZipBox = New-TextBox $cloudTab 230 20 610
$sevenZipBrowse = New-Button $cloudTab 'Browse...' 850 18 100
$sevenZipBrowse.Add_Click({ Select-FileInto $sevenZipBox 'Executables (*.exe)|*.exe|All files (*.*)|*.*' })

New-Label $cloudTab 'Archive password' 20 70 210 | Out-Null
$passwordBox = New-TextBox $cloudTab 230 66 300 -Password
New-Label $cloudTab 'Confirm password' 550 70 140 | Out-Null
$passwordConfirmBox = New-TextBox $cloudTab 690 66 260 -Password

$passwordHelp = New-Object Windows.Forms.Label
$passwordHelp.Text = 'Password is stored with Windows DPAPI for this user and computer. Leave blank to keep the saved password.'
$passwordHelp.Location = New-Object Drawing.Point(230, 96)
$passwordHelp.Size = New-Object Drawing.Size(720, 38)
$passwordHelp.ForeColor = [Drawing.Color]::DimGray
$cloudTab.Controls.Add($passwordHelp)

New-Label $cloudTab 'Compression level (0-9)' 20 150 210 | Out-Null
$compressionLevel = New-Object Windows.Forms.NumericUpDown
$compressionLevel.Location = New-Object Drawing.Point(230, 146)
$compressionLevel.Size = New-Object Drawing.Size(80, 25)
$compressionLevel.Minimum = 0
$compressionLevel.Maximum = 9
$compressionLevel.Value = 7
$cloudTab.Controls.Add($compressionLevel)

New-Label $cloudTab 'Split volume size in GB (0 = off)' 370 150 240 | Out-Null
$splitSize = New-Object Windows.Forms.NumericUpDown
$splitSize.Location = New-Object Drawing.Point(620, 146)
$splitSize.Size = New-Object Drawing.Size(100, 25)
$splitSize.Minimum = 0
$splitSize.Maximum = 500
$splitSize.Value = 0
$cloudTab.Controls.Add($splitSize)

New-Label $cloudTab 'rclone executable' 20 210 210 | Out-Null
$rcloneBox = New-TextBox $cloudTab 230 206 610
$rcloneBrowse = New-Button $cloudTab 'Browse...' 850 204 100
$rcloneBrowse.Add_Click({ Select-FileInto $rcloneBox 'Executables (*.exe)|*.exe|All files (*.*)|*.*' })

New-Label $cloudTab 'rclone config (optional)' 20 250 210 | Out-Null
$rcloneConfigBox = New-TextBox $cloudTab 230 246 610
$rcloneConfigBrowse = New-Button $cloudTab 'Browse...' 850 244 100
$rcloneConfigBrowse.Add_Click({ Select-FileInto $rcloneConfigBox 'rclone config (rclone.conf)|*.conf|All files (*.*)|*.*' })

New-Label $cloudTab 'OneDrive destination' 20 290 210 | Out-Null
$destinationBox = New-TextBox $cloudTab 230 286 610
$destinationBox.Text = "onedrive:HyperV-Backups/$env:COMPUTERNAME"
$configRcloneButton = New-Button $cloudTab 'rclone config' 850 284 100
$configRcloneButton.Add_Click({
    try {
        if (-not (Test-Path -LiteralPath $rcloneBox.Text -PathType Leaf)) { throw 'Select rclone.exe first.' }
        Start-Process -FilePath 'cmd.exe' -ArgumentList ('/k ""{0}" config"' -f $rcloneBox.Text)
    }
    catch { [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'rclone', 'OK', 'Error') | Out-Null }
})

New-Label $cloudTab 'Parallel transfers' 20 340 210 | Out-Null
$transfers = New-Object Windows.Forms.NumericUpDown
$transfers.Location = New-Object Drawing.Point(230, 336)
$transfers.Size = New-Object Drawing.Size(80, 25)
$transfers.Minimum = 1
$transfers.Maximum = 16
$transfers.Value = 2
$cloudTab.Controls.Add($transfers)

New-Label $cloudTab 'Parallel checkers' 370 340 180 | Out-Null
$checkers = New-Object Windows.Forms.NumericUpDown
$checkers.Location = New-Object Drawing.Point(550, 336)
$checkers.Size = New-Object Drawing.Size(80, 25)
$checkers.Minimum = 1
$checkers.Maximum = 32
$checkers.Value = 4
$cloudTab.Controls.Add($checkers)

$deleteLocalCheck = New-Object Windows.Forms.CheckBox
$deleteLocalCheck.Text = 'Delete local archive only after rclone verification succeeds'
$deleteLocalCheck.Location = New-Object Drawing.Point(230, 390)
$deleteLocalCheck.Size = New-Object Drawing.Size(450, 25)
$cloudTab.Controls.Add($deleteLocalCheck)

$securityNote = New-Object Windows.Forms.Label
$securityNote.Text = "Archives are created as 7z/LZMA2 with AES-256 encryption and encrypted filenames (-mhe=on).`r`nDuring 7-Zip execution, the password can briefly be visible to a local administrator in the process command line."
$securityNote.Location = New-Object Drawing.Point(230, 440)
$securityNote.Size = New-Object Drawing.Size(700, 60)
$securityNote.ForeColor = [Drawing.Color]::DarkRed
$cloudTab.Controls.Add($securityNote)

# Run tab
$logBox = New-Object Windows.Forms.RichTextBox
$logBox.Dock = 'Fill'
$logBox.Margin = New-Object Windows.Forms.Padding(10)
$logBox.ReadOnly = $true
$logBox.Font = New-Object Drawing.Font('Consolas', 9)
$logBox.BackColor = [Drawing.Color]::FromArgb(25, 25, 25)
$logBox.ForeColor = [Drawing.Color]::Gainsboro
$runTab.Controls.Add($logBox)

# Persistent primary workflow buttons. FlowLayoutPanel owns their positions,
# allowing wrapping instead of clipping under display scaling.
$runButton = New-Button $commandPanel 'Start Backup' 0 0 150
$runButton.Name = 'StartBackupButton'
$runButton.Height = 36
$runButton.Font = New-Object Drawing.Font($form.Font, [Drawing.FontStyle]::Bold)
$runButton.BackColor = [Drawing.Color]::FromArgb(0, 120, 70)
$runButton.ForeColor = [Drawing.Color]::White
$runButton.UseVisualStyleBackColor = $false
$runButton.Margin = New-Object Windows.Forms.Padding(4)

$testButton = New-Button $commandPanel 'Validate' 0 0 120
$testButton.Name = 'ValidateButton'
$testButton.Height = 36
$testButton.Margin = New-Object Windows.Forms.Padding(4)

$saveButton = New-Button $commandPanel 'Save Config' 0 0 120
$saveButton.Name = 'SaveConfigButton'
$saveButton.Height = 36
$saveButton.Margin = New-Object Windows.Forms.Padding(4)

$cancelButton = New-Button $commandPanel 'Cancel Backup' 0 0 130
$cancelButton.Name = 'CancelBackupButton'
$cancelButton.Height = 36
$cancelButton.Margin = New-Object Windows.Forms.Padding(4)
$cancelButton.Enabled = $false

$openLogButton = New-Button $commandPanel 'Open Log Folder' 0 0 140
$openLogButton.Name = 'OpenLogFolderButton'
$openLogButton.Height = 36
$openLogButton.Margin = New-Object Windows.Forms.Padding(4)

$buttonToolTip = New-Object Windows.Forms.ToolTip
$buttonToolTip.SetToolTip($runButton, 'Save the configuration and start the complete Hyper-V backup, encryption, upload, and verification workflow.')
$buttonToolTip.SetToolTip($testButton, 'Save and validate the configuration and dependencies without starting a backup.')
$buttonToolTip.SetToolTip($cancelButton, 'Stop the running backup process and its child processes.')
$form.AcceptButton = $runButton

function Append-Log {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return }
    if ($form.InvokeRequired) {
        [void]$form.BeginInvoke([Action[string]]{ param($line) Append-Log $line }, $Text)
        return
    }
    $logBox.AppendText($Text + [Environment]::NewLine)
    $logBox.SelectionStart = $logBox.TextLength
    $logBox.ScrollToCaret()
}

function Save-Configuration {
    $required = @{
        'Upstream script' = $upstreamBox.Text
        'Backup folder' = $backupToBox.Text
        'Working folder' = $workDirBox.Text
        'Log folder' = $logDirBox.Text
        '7-Zip executable' = $sevenZipBox.Text
        'rclone executable' = $rcloneBox.Text
        'OneDrive destination' = $destinationBox.Text
    }
    foreach ($key in $required.Keys) {
        if ([string]::IsNullOrWhiteSpace($required[$key])) { throw "$key is required." }
    }

    if ($passwordBox.Text) {
        if ($passwordBox.Text -ne $passwordConfirmBox.Text) { throw 'Archive passwords do not match.' }
        if ($passwordBox.Text.Length -lt 12) { throw 'Use an archive password of at least 12 characters.' }
        if ($passwordBox.Text.Contains(',')) { throw 'The archive password cannot contain a comma.' }
        $secure = ConvertTo-SecureString -String $passwordBox.Text -AsPlainText -Force
        $script:ExistingPasswordDpapi = $secure | ConvertFrom-SecureString
    }
    if ([string]::IsNullOrWhiteSpace($script:ExistingPasswordDpapi)) { throw 'Enter an archive password.' }

    $selectedNames = @($vmList.CheckedItems | ForEach-Object { [string]$_ })
    if ($selectionCombo.SelectedItem -eq 'Selected' -and $selectedNames.Count -eq 0) {
        throw 'Check at least one VM when using Selected mode.'
    }
    if ($selectionCombo.SelectedItem -eq 'Prefix' -and [string]::IsNullOrWhiteSpace($prefixBox.Text)) {
        throw 'Enter a VM name prefix when using Prefix mode.'
    }

    $configObject = [ordered]@{
        UpstreamScript = $upstreamBox.Text
        BackupTo = $backupToBox.Text
        WorkDir = $workDirBox.Text
        LogDir = $logDirBox.Text
        KeepDays = [int]$keepDays.Value
        Selection = [ordered]@{
            Mode = [string]$selectionCombo.SelectedItem
            Prefix = $prefixBox.Text
            VmNames = $selectedNames
        }
        Backup = [ordered]@{
            CaptureState = [string]$captureCombo.SelectedItem
            NoPerms = $noPermsCheck.Checked
            LowDisk = $lowDiskCheck.Checked
            OptimiseVHD = $optimiseCheck.Checked
        }
        Encryption = [ordered]@{
            SevenZipPath = $sevenZipBox.Text
            PasswordDpapi = $script:ExistingPasswordDpapi
            CompressionLevel = [int]$compressionLevel.Value
            SplitVolumeGB = [int]$splitSize.Value
        }
        Rclone = [ordered]@{
            ExePath = $rcloneBox.Text
            ConfigPath = $rcloneConfigBox.Text
            Destination = $destinationBox.Text
            Transfers = [int]$transfers.Value
            Checkers = [int]$checkers.Value
        }
        DeleteLocalAfterUpload = $deleteLocalCheck.Checked
    }

    $directory = Split-Path -Parent ([IO.Path]::GetFullPath($ConfigPath))
    if (-not (Test-Path -LiteralPath $directory)) { New-Item -Path $directory -ItemType Directory -Force | Out-Null }
    $configObject | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $ConfigPath -Encoding UTF8
    $passwordBox.Clear()
    $passwordConfirmBox.Clear()
    Append-Log "Saved configuration: $ConfigPath"
}

function Set-RunningState {
    param([bool]$Running)
    $runButton.Enabled = -not $Running
    $testButton.Enabled = -not $Running
    $saveButton.Enabled = -not $Running
    $cancelButton.Enabled = $Running
}

function Start-Runner {
    param([switch]$ValidateOnly)
    Save-Configuration
    if (-not (Test-Path -LiteralPath $runnerPath -PathType Leaf)) { throw "Runner not found: $runnerPath" }

    $modeArg = if ($ValidateOnly) { ' -ValidateOnly' } else { '' }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -ConfigPath "{1}"{2}' -f $runnerPath, ([IO.Path]::GetFullPath($ConfigPath)), $modeArg
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true

    $process = New-Object Diagnostics.Process
    $process.StartInfo = $psi
    $process.EnableRaisingEvents = $true
    $process.add_OutputDataReceived({ param($sender, $eventArgs) if ($eventArgs.Data) { Append-Log $eventArgs.Data } })
    $process.add_ErrorDataReceived({ param($sender, $eventArgs) if ($eventArgs.Data) { Append-Log ("ERROR: {0}" -f $eventArgs.Data) } })
    $process.add_Exited({
        $exitCode = $sender.ExitCode
        [void]$form.BeginInvoke([Action]{
            Append-Log ("Process finished with exit code {0}." -f $exitCode)
            Set-RunningState $false
            $script:CurrentProcess = $null
        })
    })

    $script:CurrentProcess = $process
    Set-RunningState $true
    $tabs.SelectedTab = $runTab
    Append-Log ('-' * 80)
    if ($ValidateOnly) { Append-Log 'Validating configuration...' }
    else { Append-Log 'Starting backup...' }
    [void]$process.Start()
    $process.BeginOutputReadLine()
    $process.BeginErrorReadLine()
}

$saveButton.Add_Click({
    try { Save-Configuration; [Windows.Forms.MessageBox]::Show('Configuration saved.', 'Hyper-V Backup Cloud', 'OK', 'Information') | Out-Null }
    catch { [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Configuration error', 'OK', 'Error') | Out-Null }
})
$testButton.Add_Click({ try { Start-Runner -ValidateOnly } catch { [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Validation error', 'OK', 'Error') | Out-Null } })
$runButton.Add_Click({ try { Start-Runner } catch { Set-RunningState $false; [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Backup error', 'OK', 'Error') | Out-Null } })
$cancelButton.Add_Click({
    if ($script:CurrentProcess -and -not $script:CurrentProcess.HasExited) {
        Start-Process -FilePath 'taskkill.exe' -ArgumentList "/PID $($script:CurrentProcess.Id) /T /F" -WindowStyle Hidden -Wait
        Append-Log 'Cancellation requested.'
    }
})
$openLogButton.Add_Click({ if (Test-Path -LiteralPath $logDirBox.Text) { Start-Process explorer.exe $logDirBox.Text } })

# Load saved configuration if available.
if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
    try {
        $saved = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
        $upstreamBox.Text = [string]$saved.UpstreamScript
        $backupToBox.Text = [string]$saved.BackupTo
        $workDirBox.Text = [string]$saved.WorkDir
        $logDirBox.Text = [string]$saved.LogDir
        $keepDays.Value = [decimal][int]$saved.KeepDays
        $selectionCombo.SelectedItem = [string]$saved.Selection.Mode
        $prefixBox.Text = [string]$saved.Selection.Prefix
        $noPermsCheck.Checked = [bool]$saved.Backup.NoPerms
        $lowDiskCheck.Checked = [bool]$saved.Backup.LowDisk
        $optimiseCheck.Checked = [bool]$saved.Backup.OptimiseVHD
        $captureCombo.SelectedItem = [string]$saved.Backup.CaptureState
        if ($null -eq $captureCombo.SelectedItem) { $captureCombo.SelectedIndex = 0 }
        $sevenZipBox.Text = [string]$saved.Encryption.SevenZipPath
        $script:ExistingPasswordDpapi = [string]$saved.Encryption.PasswordDpapi
        $compressionLevel.Value = [decimal][int]$saved.Encryption.CompressionLevel
        $splitSize.Value = [decimal][int]$saved.Encryption.SplitVolumeGB
        $rcloneBox.Text = [string]$saved.Rclone.ExePath
        $rcloneConfigBox.Text = [string]$saved.Rclone.ConfigPath
        $destinationBox.Text = [string]$saved.Rclone.Destination
        $transfers.Value = [decimal][int]$saved.Rclone.Transfers
        $checkers.Value = [decimal][int]$saved.Rclone.Checkers
        $deleteLocalCheck.Checked = [bool]$saved.DeleteLocalAfterUpload

        try {
            Import-Module Hyper-V -ErrorAction Stop
            $selected = @($saved.Selection.VmNames | ForEach-Object { [string]$_ })
            foreach ($name in @(Get-VM | Sort-Object Name | Select-Object -ExpandProperty Name)) {
                [void]$vmList.Items.Add($name, ($name -in $selected))
            }
        }
        catch { Append-Log ("VM list will be loaded when requested: {0}" -f $_.Exception.Message) }
    }
    catch { Append-Log ("Could not load configuration: {0}" -f $_.Exception.Message) }
}
else {
    $upstreamBox.Text = Join-Path $PSScriptRoot 'Hyper-V-Backup.ps1'
    $backupToBox.Text = 'D:\HyperV-Backups'
    $workDirBox.Text = 'D:\HyperV-Backup-Work'
    $logDirBox.Text = 'D:\HyperV-Backup-Logs'
    $sevenZipBox.Text = "$env:ProgramFiles\7-Zip\7z.exe"
    $rcloneCommand = Get-Command rclone.exe -ErrorAction SilentlyContinue
    if ($rcloneCommand) { $rcloneBox.Text = $rcloneCommand.Source }
    else {
        $rcloneCandidates = @(
            $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\rclone.exe' }),
            $(if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'WinGet\Links\rclone.exe' }),
            $(if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'rclone\rclone.exe' })
        ) | Where-Object { $_ }
        $rcloneBox.Text = [string]($rcloneCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1)
        if ([string]::IsNullOrWhiteSpace($rcloneBox.Text)) {
            $packageRoots = @(
                $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages' }),
                $(if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'WinGet\Packages' })
            ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) }
            foreach ($packageRoot in $packageRoots) {
                $packageExecutable = Get-ChildItem -Path (Join-Path $packageRoot 'Rclone.Rclone_*') -Filter 'rclone.exe' -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($packageExecutable) { $rcloneBox.Text = $packageExecutable.FullName; break }
            }
        }
        if ([string]::IsNullOrWhiteSpace($rcloneBox.Text)) { $rcloneBox.Text = "$env:ProgramFiles\rclone\rclone.exe" }
    }
}

$form.Add_FormClosing({
    param($sender, $eventArgs)
    if ($script:CurrentProcess -and -not $script:CurrentProcess.HasExited) {
        $choice = [Windows.Forms.MessageBox]::Show('A backup is still running. Cancel it and close?', 'Hyper-V Backup Cloud', 'YesNo', 'Warning')
        if ($choice -ne [Windows.Forms.DialogResult]::Yes) { $eventArgs.Cancel = $true }
        else { Start-Process -FilePath 'taskkill.exe' -ArgumentList "/PID $($script:CurrentProcess.Id) /T /F" -WindowStyle Hidden -Wait }
    }
})

# Clamp the autoscaled form to the active monitor after DPI scaling has been
# applied. On smaller displays the tab pages scroll, while the command row stays
# visible. If the preferred size cannot fit, start maximized within the working
# area rather than allowing the bottom controls to fall below the taskbar.
$form.Add_Shown({
    $workingArea = [Windows.Forms.Screen]::FromControl($form).WorkingArea
    $availableWidth = [Math]::Max(640, $workingArea.Width - 20)
    $availableHeight = [Math]::Max(480, $workingArea.Height - 20)
    if ($form.Width -gt $availableWidth -or $form.Height -gt $availableHeight) {
        $form.WindowState = [Windows.Forms.FormWindowState]::Maximized
    }
})

[void]$form.ShowDialog()
