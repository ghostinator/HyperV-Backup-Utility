# Changelog

## 1.0.2 — 2026-12-03

- Moved the primary workflow buttons out of the `Run and Log` tab into a persistent bottom command bar that remains visible from every tab.
- Added a prominent green **Start Backup** button and wired it to the complete save, backup, encryption, upload, and verification workflow.
- Made **Start Backup** the form's default Enter-key action.
- Added responsive button wrapping and scrolling so Validate, Save Config, Cancel Backup, and Open Log Folder remain reachable at common display sizes and scaling levels.
- Enabled DPI-aware form scaling and automatic maximization when the autoscaled preferred size does not fit the active monitor.
- Reduced the minimum window size and enabled scrolling on configuration tabs so fixed-position fields and browse controls cannot become permanently inaccessible.
- Changed the log view to fill its tab instead of using a fixed pixel rectangle.

## 1.0.1 — 2026-12-03

- Restricted both dependency installations to the WinGet community repository with `--source winget`, preventing a broken `msstore` source from aborting installation.
- Added executable detection before and after installation, including WinGet link and package locations.
- Preserved WinGet output and added signed/hexadecimal exit-code diagnostics and a manual-install fallback.
- Replaced the one-line GUI launcher with an elevation-aware diagnostic launcher.
- Added checks for missing package files and Windows PowerShell, explicit STA mode, visible nonzero exit handling, and a pause on failure.
- Added a GUI startup trap that displays startup failures in a message box when no console is available.
