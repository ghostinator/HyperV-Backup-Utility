# Hyper-V Backup Cloud

A Windows PowerShell 5.1 companion layer for [Digressive/HyperV-Backup-Utility](https://github.com/Digressive/HyperV-Backup-Utility). It adds:

- a Windows Forms GUI;
- enforced 7z/LZMA2 compression;
- AES-256 archive encryption with encrypted filenames;
- DPAPI-protected password storage;
- rclone upload to OneDrive (or any rclone remote);
- preflight checks, post-archive testing, remote verification, and optional deletion of verified local archives.

The cloud workflow stays in separate companion files. The initializer makes one narrow change to the downloaded upstream script: it redacts the `-SzOptions` configuration log entry so the archive password is never written to the backup log. Keeping the rest separate makes upstream updates easier and keeps the added workflow reviewable.

## Files

| File | Purpose |
|---|---|
| `HyperV-Backup-Cloud-GUI.ps1` | Elevated Windows Forms configuration and run UI |
| `Invoke-HyperVBackupCloud.ps1` | Headless runner for GUI use or Task Scheduler |
| `Initialize-HyperVBackupCloud.ps1` | Downloads a pinned upstream script and optionally installs dependencies |
| `config.example.json` | Configuration schema example; do not use it for a real password |
| `Launch-GUI.cmd` | Convenience launcher |
| `CHANGELOG.md` / `VERSION.txt` | Package release history and version |

`config.json` and the downloaded upstream script are intentionally ignored by Git.

## Requirements

- A Windows Hyper-V host with the Hyper-V PowerShell module
- Windows PowerShell 5.1
- 7-Zip installed (normally `C:\Program Files\7-Zip\7z.exe`)
- rclone installed and a OneDrive remote configured
- Enough local free space for the exported VM and encrypted archive
- An account with permission to administer Hyper-V

## Install

1. Copy this folder to the Hyper-V host, for example:

   ```powershell
   C:\Program Files\HyperV-Backup-Cloud
   ```

2. Open **Windows PowerShell as Administrator** and initialize it:

   ```powershell
   Set-ExecutionPolicy -Scope Process Bypass
   cd 'C:\Program Files\HyperV-Backup-Cloud'
   .\Initialize-HyperVBackupCloud.ps1 -InstallDependencies
   ```

   Omit `-InstallDependencies` if 7-Zip and rclone are already installed. Dependency installation explicitly uses `winget --source winget`; it does not query `msstore`, so a broken Microsoft Store source cannot abort these community-repository installations. Existing executable installations are detected and skipped. If winget returns an error but the executable is present, initialization reports a warning and continues. Otherwise it reports both the signed and hexadecimal exit codes plus a manual-install fallback.

   The initializer downloads the upstream script from a pinned commit and applies one required security patch: it replaces the upstream configuration log entry that would otherwise print the complete `-SzOptions` string (including the archive password) with a redacted entry. Use `-Force` to replace a previously downloaded copy.

3. Configure rclone interactively:

   ```powershell
   & 'C:\Program Files\rclone\rclone.exe' config
   ```

   Create a Microsoft OneDrive remote. The examples use the remote name `onedrive`. Confirm it works:

   ```powershell
   & 'C:\Program Files\rclone\rclone.exe' lsd 'onedrive:'
   ```

4. Double-click `Launch-GUI.cmd`, or run it from Command Prompt. The launcher checks that the package is complete, requests elevation itself, starts Windows PowerShell in STA mode, and preserves the console when startup fails so the error and exit code remain visible. You can also launch the script directly:

   ```powershell
   .\HyperV-Backup-Cloud-GUI.ps1
   ```

5. Configure paths, VM selection, archive password, and the rclone destination. The persistent command bar at the bottom of the window is visible from every tab. Select **Validate** first, then select the green **Start Backup** button to save the current configuration and start the full backup workflow.

### GUI layout and display scaling

- **Start Backup**, **Validate**, **Save Config**, **Cancel Backup**, and **Open Log Folder** are in a persistent bottom command bar rather than inside a tab.
- The command bar wraps instead of clipping when horizontal space is limited.
- Configuration tabs become scrollable when the window or effective DPI-scaled workspace is smaller than their contents.
- If the DPI-scaled preferred window does not fit the active monitor, the GUI starts maximized inside the monitor's working area so the command bar remains above the Windows taskbar.
- Pressing **Enter** activates **Start Backup** unless another control consumes the key.

## Recommended initial settings

- **Final local backup folder:** a dedicated local volume, such as `D:\HyperV-Backups`
- **Working folder:** fast local storage with capacity for the largest VM
- **Compression level:** `7`; levels `8` and `9` often add substantial time for virtual disks with limited space savings
- **Split volume:** `0` for one archive, or a suitable part size when individual archives could become exceptionally large
- **Destination:** `onedrive:HyperV-Backups/HOSTNAME`
- **Delete local after upload:** leave disabled until restore testing is complete

## Backup flow

1. Validate the upstream script, 7-Zip, rclone, folders, Hyper-V module, VM selection, and OneDrive destination.
2. Write an exact temporary VM list and invoke the upstream utility.
3. Force 7z output with LZMA2, the selected compression level, multithreading, AES-256 password encryption, and filename/header encryption (`-mhe=on`).
4. Detect newly produced `.7z` or split `.7z.001`/`.002` files.
5. Test every new archive set with 7-Zip.
6. Upload each file with `rclone copyto`.
7. Verify each uploaded file with `rclone check`.
8. Delete local archive parts only if requested and only after every upload and check succeeds.

If any validation, archive test, upload, or remote check fails, the runner exits with code `1` and leaves local data in place.

## VM selection

- **Running:** VMs currently in the `Running` state
- **All:** every VM returned by `Get-VM`
- **Prefix:** VMs whose names start with the configured text
- **Selected:** only the checked VMs in the GUI

The runner resolves the selection before starting and passes a generated list to the upstream script. This prevents the GUI selection from drifting into a different upstream default.

## Encryption and password handling

The GUI converts the archive password with `ConvertFrom-SecureString`. On Windows PowerShell, this uses DPAPI, so the encrypted value in `config.json` can normally be decrypted only by the same Windows account on the same computer.

Important limitations:

- DPAPI protects the password **at rest**, not from a fully compromised Hyper-V host.
- 7-Zip receives its password as a process argument. A local administrator may be able to observe it briefly while 7-Zip runs.
- The runner refuses to use an unpatched upstream script that contains the known `-SzOptions` password-logging statement.
- Losing both the password and the DPAPI-capable Windows profile makes the archives unrecoverable.

Store a recovery copy of the archive password in an approved password manager. Do not commit `config.json`.
Use at least 12 characters and do not use a comma; the upstream utility uses commas to separate 7-Zip options.

For defense in depth, the rclone destination can itself be an rclone `crypt` remote layered over OneDrive. The archive remains encrypted independently either way.

## Restore test

A backup is not proven until it is restored.

1. Download all parts for one VM backup:

   ```powershell
   rclone copy 'onedrive:HyperV-Backups/HOSTNAME' 'D:\Restore-Test' --include '/VMNAME*.7z*'
   ```

2. Test and extract from the `.7z` file, or from `.7z.001` for split archives:

   ```powershell
   & 'C:\Program Files\7-Zip\7z.exe' t 'D:\Restore-Test\VMNAME-....7z.001'
   & 'C:\Program Files\7-Zip\7z.exe' x 'D:\Restore-Test\VMNAME-....7z.001' -o'D:\Restore-Test\Extracted'
   ```

3. In Hyper-V Manager, use **Import Virtual Machine** and select the extracted export.
4. Prefer an isolated test host/network. Confirm the VM boots and its application data is usable.

## Unattended Task Scheduler use

After the GUI has saved and validated `config.json`, create a task that runs as the **same Windows user** that saved the password. Use:

- **Program:** `powershell.exe`
- **Arguments:**

  ```text
  -NoProfile -ExecutionPolicy Bypass -File "C:\Program Files\HyperV-Backup-Cloud\Invoke-HyperVBackupCloud.ps1" -ConfigPath "C:\Program Files\HyperV-Backup-Cloud\config.json"
  ```

- **Start in:** `C:\Program Files\HyperV-Backup-Cloud`
- Enable **Run with highest privileges**.
- Do not switch the task to another account unless that account opens the GUI and saves its own DPAPI-protected password.

Validate the exact scheduled identity before enabling unattended runs:

```powershell
.\Invoke-HyperVBackupCloud.ps1 -ConfigPath .\config.json -ValidateOnly
```

## Operational safeguards

- Use a dedicated OneDrive folder or remote path for each Hyper-V host.
- Keep at least one known-good local backup while commissioning uploads.
- Use OneDrive retention/versioning as a secondary control, not the only retention policy.
- Monitor Task Scheduler exit codes and the log folder.
- Periodically perform a full download, decryption, import, and boot test.
- Avoid `NoPerms` unless normal Hyper-V export cannot access the target; that mode saves running VMs while it copies their files.

## Updating the upstream utility

The initializer pins an upstream commit to avoid silent behavior changes. To adopt a newer upstream version:

1. Review the upstream changelog and source.
2. Change `$upstreamCommit` in `Initialize-HyperVBackupCloud.ps1`.
3. Run the initializer with `-Force`.
4. Run **Validate**, a small test backup, and a restore test before production use.

## Troubleshooting

- **Destination preflight fails:** run `rclone lsd onedrive:` under the same Windows account; check the remote name, config path, and OAuth token.
- **No archives produced:** inspect the upstream backup log. Common causes are VM export permissions, insufficient working space, and an invalid VM name.
- **Password cannot be decrypted:** the config was created by another account or copied from another host. Re-enter and save the password in the GUI.
- **7-Zip not found:** browse to `7z.exe` in the GUI; the upstream utility also expects the standard Program Files installation.
- **Scheduled task works interactively but not unattended:** verify the task identity, highest-privilege setting, rclone config location, and access to all local/UNC paths.
- **`msstore` certificate or source failure during initialization:** use this corrected package. Its installer specifies `--source winget` for both dependencies, so WinGet does not search the Store source. To reproduce manually, run `winget install --id 7zip.7zip --exact --source winget` and `winget install --id Rclone.Rclone --exact --source winget`.
- **The launcher seems to do nothing:** run `Launch-GUI.cmd` again and accept the UAC prompt. The corrected launcher opens an elevated Command Prompt, prints the PowerShell startup error if one occurs, and pauses on a nonzero exit. A missing GUI script, missing Windows PowerShell, declined elevation, and GUI startup failure now produce separate actionable messages.

## License and upstream attribution

The upstream project is authored by Mike Galvin and published under the MIT license. Review and retain the upstream license when redistributing the upstream script. This companion implementation is intended to be kept alongside, rather than substituted for, the upstream notices.
