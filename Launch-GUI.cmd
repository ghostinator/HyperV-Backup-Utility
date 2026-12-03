@echo off
setlocal EnableExtensions
title Hyper-V Backup Cloud Launcher

set "APPDIR=%~dp0"
set "GUISCRIPT=%APPDIR%HyperV-Backup-Cloud-GUI.ps1"
set "CONFIGFILE=%APPDIR%config.json"

if not exist "%GUISCRIPT%" (
    echo.
    echo ERROR: The GUI script was not found:
    echo   %GUISCRIPT%
    echo.
    echo Extract the complete package to one folder and run this launcher again.
    pause
    exit /b 2
)

where powershell.exe >nul 2>&1
if errorlevel 1 (
    echo.
    echo ERROR: Windows PowerShell 5.1 ^(powershell.exe^) was not found.
    echo This package requires Windows PowerShell, not only PowerShell 7.
    echo.
    pause
    exit /b 3
)

if /i "%~1"=="--elevated" goto :run_gui

rem Test the current token without relying on the Server service or fltmc.
powershell.exe -NoProfile -Command "$id=[Security.Principal.WindowsIdentity]::GetCurrent(); $p=New-Object Security.Principal.WindowsPrincipal($id); if($p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){exit 0}else{exit 1}" >nul 2>&1
if not errorlevel 1 goto :run_gui

echo Requesting administrative privileges...
set "HVB_LAUNCHER=%~f0"
powershell.exe -NoProfile -Command "try { $q=[char]34; $cmd='call '+$q+$env:HVB_LAUNCHER+$q+' --elevated'; Start-Process -FilePath $env:ComSpec -Verb RunAs -ArgumentList @('/d','/c',$cmd); exit 0 } catch { Write-Host ('ERROR: Could not start the elevated launcher: ' + $_.Exception.Message) -ForegroundColor Red; exit 1 }"
if errorlevel 1 (
    echo.
    echo Administrative elevation was cancelled or failed.
    echo Right-click Launch-GUI.cmd and select "Run as administrator", then try again.
    echo.
    pause
    exit /b 4
)
exit /b 0

:run_gui
pushd "%APPDIR%" >nul 2>&1
if errorlevel 1 (
    echo.
    echo ERROR: Could not enter the application directory:
    echo   %APPDIR%
    echo.
    pause
    exit /b 5
)

echo Starting Hyper-V Backup Cloud...
echo If startup fails, the error will remain visible in this window.
echo.
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%GUISCRIPT%" -ConfigPath "%CONFIGFILE%"
set "GUIEXIT=%ERRORLEVEL%"
popd

if not "%GUIEXIT%"=="0" (
    echo.
    echo ERROR: Hyper-V Backup Cloud exited with code %GUIEXIT%.
    echo Review the PowerShell error above. The window will remain open.
    echo.
    pause
    exit /b %GUIEXIT%
)

exit /b 0
