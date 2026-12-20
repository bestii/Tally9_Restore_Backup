# Packaging a single-file tray .exe on Windows with Python 3.13

Type: research
Status: open
Blocked by: none

## Question

What is the least-friction way to ship a **no-install tray app as a single `.exe`** to a non-technical Windows 11 shop PC, built on a dev machine that has Python 3.13, Node and Git (no .NET SDK)?

Specifically:

- Is **PyInstaller 6.x** compatible with Python 3.13 today? `--onefile` vs `--onedir` trade-offs for this case (startup time, antivirus scanning, temp extraction).
- Tray icon libraries that survive packaging (`pystray` + Pillow, alternatives), and how to ship **no console window** while still being able to log.
- How the app starts at login without admin rights: Startup-folder shortcut vs `HKCU\...\Run`. Which is more robust for a non-technical user, and can the installer-less app create it itself?
- **Windows Defender / SmartScreen** false positives on unsigned PyInstaller binaries — how real is the risk, what reduces it, and what is the cheapest mitigation (code signing is probably out of budget).
- Permissions: writing to a second drive, a cloud-synced folder, and the Tally data path without elevation.
- Alternatives if PyInstaller disappoints: Nuitka, a PowerShell + WinForms app, Go. Brief comparison, one recommendation.

Deliverable: a findings file with one recommended packaging approach, the exact build command shape, and the known pitfalls, each claim cited to primary docs.
