# Packaging a single-file tray .exe on Windows with Python 3.13

Type: research
Status: resolved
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

## Answer

**Recommended approach:** Build with **PyInstaller 6.22.3** on Python 3.13 in `--onefile --windowed --noupx` mode, using **`pystray` 0.19.5 + Pillow** for the tray icon.

- **Build workflow:** Test and debug in `--onedir` first, then ship `--onefile` (`dist\TallyBackup.exe`). Do **not** pass `--uac-admin` (keep `asInvoker`). Add `--icon` and `--version-file`. If a frozen backend import error occurs, add `--hidden-import pystray._win32`.
- **No console, still observable:** `--windowed` drops stdout/stderr, so log to `%LOCALAPPDATA%\TallyBackup\logs\tallybackup.log` with `RotatingFileHandler`, hook `sys.excepthook` / `threading.excepthook`, and surface failures via tray icon state + `icon.notify(...)`. Store no state relative to `cwd` or `_MEIPASS`; use `os.path.dirname(sys.executable)` for exe-relative paths.
- **Autostart (no admin):** Manage `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` directly with stdlib `winreg` behind a checkable **"Start with Windows"** tray toggle (only write/delete on toggle, never on every launch; keep the path stable and under 260 chars). Startup-folder `.lnk` is the fallback if needed.
- **AV / SmartScreen / Defender pitfalls:**
  - Deliver by USB/local copy to avoid Mark-of-the-Web (and thus SmartScreen's download warning).
  - Check **Smart App Control** during shop-machine inventory — if enforced, unsigned binaries are blocked outright with no "Run anyway".
  - Check **Controlled Folder Access** and keep cloud backups outside `Documents`/`Desktop`/`Pictures` (e.g. `%USERPROFILE%\OneDrive\TallyBackup`).
  - Test against Defender before the site visit; if flagged, submit as a false positive to Microsoft Security Intelligence.
- **Permissions:** Keep exe in `%LOCALAPPDATA%\Programs\TallyBackup\`, config/logs in `%LOCALAPPDATA%\TallyBackup\`, and verify writability of the second drive folder and configured cloud folder on first run.
- **Fallback:** `--onedir` zip/unzip if `--onefile` hits extraction heuristics or crashes. Nuitka, PowerShell+WinForms, and Go are documented as later alternatives only if PyInstaller fails persistently.

Full findings, build command shape, and citations: [research/03-tray-exe-packaging.md](../research/03-tray-exe-packaging.md).
