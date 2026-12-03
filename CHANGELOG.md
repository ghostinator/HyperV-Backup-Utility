# Changelog

## 1.0.1 — 2026-12-03

- Restricted both dependency installations to the WinGet community repository with `--source winget`, preventing a broken `msstore` source from aborting installation.
- Added executable detection before and after installation, including WinGet link and package locations.
- Preserved WinGet output and added signed/hexadecimal exit-code diagnostics and a manual-install fallback.
- Replaced the one-line GUI launcher with an elevation-aware diagnostic launcher.
- Added checks for missing package files and Windows PowerShell, explicit STA mode, visible nonzero exit handling, and a pause on failure.
- Added a GUI startup trap that displays startup failures in a message box when no console is available.
