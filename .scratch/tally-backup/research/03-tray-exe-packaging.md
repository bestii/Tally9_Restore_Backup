# Research: Packaging a single-file tray `.exe` on Windows with Python 3.13

- **Ticket:** [03 — Packaging a single-file tray .exe on Windows with Python 3.13](../issues/03-tray-exe-packaging.md)
- **Date:** 2026-12-20
- **Scope:** packaging/runtime/autostart/AV/permissions for the Tally backup tray app; one recommendation.
- **Method:** primary sources (vendor docs, official release metadata, source repositories). Where only anecdotal evidence exists it is explicitly labelled **[anecdotal]**. One local observation is labelled **[observed]**.
- **Versions verified on 2026-12-20:** PyInstaller `6.22.3` (released 2026-09-12), pystray `0.19.5` (released 2023-09-17), Nuitka `4.4.4` (released 2026-12-17).

---

## Recommendation

**Build with PyInstaller 6.22.3 on Python 3.13 in `--onefile --windowed` mode, using `pystray` 0.19.5 + Pillow for the tray icon.**

1. **Packaging:** PyInstaller `6.22.3`, built on the dev machine's Python 3.13 (supported range is Python 3.8–3.15), windowed (no console), `--noupx`, with an icon and Windows version resource. Ship `dist\TallyBackup.exe`.
2. **Tray:** `pystray` + Pillow. It is pure Python, the Windows backend is built in, and PyInstaller's official hook (in `pyinstaller-hooks-contrib`, which PyInstaller installs automatically) collects its dynamically loaded backends.
3. **Logging:** file logging via `logging.handlers.RotatingFileHandler` to `%LOCALAPPDATA%\TallyBackup\logs\`; in `--windowed` mode there is no console/stdout, so every failure must be logged and surfaced with a tray notification/state.
4. **Autostart at login:** the app writes/removes its own value under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` using Python's stdlib `winreg`, controlled by a checkable **"Start with Windows"** tray item. This needs no admin rights, no subprocess and no COM. The Startup-folder `.lnk` is an equally valid, more visible alternative (details in §4).
5. **AV/SmartScreen:** unsigned binaries will show SmartScreen's "Windows protected your PC" prompt **if downloaded from the internet**, and may be blocked outright if **Smart App Control** is enforced on the shop PC; Defender false positives on PyInstaller builds are a real but not universal risk. Deliver via USB/local copy (no Mark-of-the-Web), check Smart App Control and test on Defender before the site visit. If flagged, submit a false-positive report to Microsoft; signing (Azure Artifact Signing Basic, $9.99/month, if eligible) is the paid escalation, not the starting point.
6. **If it fails:** fall back to a `--onedir` build (zip + unzip + run the exe inside; still no installer and no Python needed). Nuitka, PowerShell + WinForms and Go are documented in §8 but are not recommended for this effort.

---

## 1. PyInstaller 6.x and Python 3.13

| Fact | Evidence |
|---|---|
| Current stable is **6.22.3 (2026-09-12)**; Python 3.13 support was added in **6.10.0 (2024-08-10)** ("Add support for Python 3.13", #8198). | [PyInstaller changelog](https://pyinstaller.org/en/stable/CHANGES.html) |
| 6.22.3 requires Python `>=3.8,<3.16` and classifies Python 3.13 as supported, so Python 3.13.13 is in range and Python 3.15 is the upper bound today. | [PyPI JSON for PyInstaller 6.22.3](https://pypi.org/pypi/pyinstaller/json) |
| 6.22.1 (2026-08-15) includes one-file parent-process validation (`GHSA-9fxf-4qw3-ghmr`) and a `--hide-console` fix — another reason to pin the latest 6.22.x rather than an older 6.x. | [PyInstaller changelog](https://pyinstaller.org/en/stable/CHANGES.html) |
| PyInstaller is not a cross-compiler: build on Windows under the target Python; it bundles the active interpreter so the shop PC needs no Python installed. | [PyInstaller — What it does](https://pyinstaller.org/en/stable/operating-mode.html), [PyPI description](https://pypi.org/project/pyinstaller/) |
| PyInstaller depends on `pyinstaller-hooks-contrib>=2026.7`, `pefile`, `pywin32-ctypes` on Windows, etc., so installing PyInstaller pulls its hook library automatically. | [PyPI JSON for PyInstaller 6.22.3](https://pypi.org/pypi/pyinstaller/json) |

### `--onefile` vs `--onedir`

| | `--onefile` | `--onedir` (default) |
|---|---|---|
| Output | A single `myscript.exe`. | A folder containing `myscript.exe` + dependencies. |
| Startup | Slower: the bootloader creates a temporary `_MEIxxxxxx` folder, decompresses and writes bundled files there, then runs from it. | No extraction of bundled files; starts faster. |
| Cleanup | Temp folder is deleted on normal exit; **left behind if the process crashes or is killed** (Task Manager), so repeated crashes leak `_MEIxxxxxx` folders in `%TEMP%`. | Nothing extracted to `%TEMP%`. |
| Debugging | Harder; PyInstaller explicitly recommends getting the app working as one-folder first. | Easy to inspect files / swap the exe. |
| Security note | PyInstaller docs warn: **do not run a one-file executable with administrator privileges**. | — |

Sources: [PyInstaller — How the One-File Program Works / Bundling to One File](https://pyinstaller.org/en/stable/operating-mode.html), [PyInstaller — usage options](https://pyinstaller.org/en/stable/usage.html).

One-file is still the right fit here because the standing decision is "single self-contained `.exe`, nothing to install" ([map](../map.md)). The startup delay is a few seconds at most for a small app, and the leaked-temp-folder case only matters if the app crashes repeatedly. **Build and test in `--onedir` first, then produce `--onefile` for delivery** — exactly the workflow PyInstaller recommends ([operating-mode docs](https://pyinstaller.org/en/stable/operating-mode.html)).

---

## 2. Tray icon library: `pystray` + Pillow

| Fact | Evidence |
|---|---|
| Latest `pystray` is **0.19.5 (2023-09-17)**, distributed as a pure-Python universal wheel (`py2.py3-none-any`), license LGPLv3. On Windows it depends only on `Pillow` and `six` (no pywin32, no Qt). | [PyPI JSON for pystray](https://pypi.org/pypi/pystray/json) |
| `win32` is the default Windows backend and supports **all pystray features**: menus (right-click on Windows), default action on primary click, checkable/radio items, dynamic menu properties via callables, `Icon.update_menu`, and notifications via `Icon.notify()`. | [pystray usage docs](https://pystray.readthedocs.io/en/latest/usage.html) |
| `Icon.run()` blocks and normally runs on the main thread; on Windows calling it from another thread is documented as safe. `run(setup=...)` runs setup in a separate thread once the icon is ready; `run_detached()` exists for integration with other event loops. | [pystray usage docs](https://pystray.readthedocs.io/en/latest/usage.html) |
| **Packaging pitfall:** pystray loads its backend dynamically, and a maintainer confirmed a frozen exe fails unless the packager is told about the backend (issue #81, closed with that explanation). | [pystray issue #81](https://github.com/moses-palmer/pystray/issues/81) |
| **The fix is already shipped:** PyInstaller's official `hook-pystray.py` in `pyinstaller-hooks-contrib` does `hiddenimports = collect_submodules("pystray")`. Because PyInstaller installs `pyinstaller-hooks-contrib` as a dependency, freezing normally "just works". If a backend `ImportError` ever appears, add `--hidden-import pystray._win32` explicitly. | [PyInstaller contrib hook](https://github.com/pyinstaller/pyinstaller-hooks-contrib/blob/master/_pyinstaller_hooks_contrib/stdhooks/hook-pystray.py), [PyPI JSON for PyInstaller](https://pypi.org/pypi/pyinstaller/json) |

### Alternatives considered

| Library | Why not chosen |
|---|---|
| `infi.systray` 0.1.12.1 (BSD, Windows-only, last release 2025-01-11) | Smallest Windows-only option and no Pillow dependency, but far fewer features (no notifications) and a tiny single-maintainer project; `pystray` covers the planned status states, menu actions and notifications. ([PyPI JSON](https://pypi.org/pypi/infi.systray/json)) |
| Qt (`QSystemTrayIcon` via PySide6 6.12.1) or wxPython (`TaskBarIcon`) | Full GUI frameworks pulled in just for a tray icon: PySide6 pulls `PySide6_Essentials`, `Addons`, `WebEngine` and `Pdf`; bundle size and build complexity grow for no benefit here. ([PySide6 on PyPI](https://pypi.org/project/PySide6/)) |
| Hand-rolled `Shell_NotifyIcon` via `ctypes`/pywin32 | No third-party tray dependency, but reimplements message loop, popup menu, icon lifetime and notification plumbing — more code to get wrong for a non-technical-user tool. |
| `winotify` 1.1.0 (2022-02-07) | Toast notifications only, not a persistent tray icon with menu. ([PyPI JSON](https://pypi.org/pypi/winotify/json)) |

`pystray` 0.19.5 has not had a release since 2023, but it is feature-complete for this use (tray, dynamic menus, notifications), pure Python, and actively covered by PyInstaller's hook library. **Verdict: pystray + Pillow.**

Pillow also lets PyInstaller convert a PNG to `.ico` for `--icon` automatically if Pillow is installed ([PyInstaller usage](https://pyinstaller.org/en/stable/usage.html)).

---

## 3. No console window while keeping logs

- **`--windowed` / `--noconsole` / `-w`** builds a GUI-subsystem exe that does not provide a console. PyInstaller: "The bootloader starts Python with no target for standard output or input" ([operating-mode — Using a Console Window](https://pyinstaller.org/en/stable/operating-mode.html), [usage](https://pyinstaller.org/en/stable/usage.html)). A `.pyw` entry script triggers the same behaviour automatically ([usage](https://pyinstaller.org/en/stable/usage.html)).
- `--hide-console {minimize-early,minimize-late,hide-late,hide-early}` exists **only for console-enabled executables** to hide/minimize a console they own; it is not the tool for a tray app — use `--windowed` ([usage](https://pyinstaller.org/en/stable/usage.html)).
- **Consequence:** in `--windowed` mode there is no stdout/stderr. "Do this when your script has a graphical interface for user input and can properly report its own diagnostics" ([operating-mode](https://pyinstaller.org/en/stable/operating-mode.html)). Logging must go to a file, and failures must be surfaced through the tray.
- **Logging destination:** `%LOCALAPPDATA%\TallyBackup\logs\tallybackup.log`. `FOLDERID_LocalAppData` is a PERUSER folder defaulting to `%LOCALAPPDATA%` (`%USERPROFILE%\AppData\Local`), i.e. writable by the logged-in user without elevation and not roamed/synced ([KNOWNFOLDERID](https://learn.microsoft.com/en-us/windows/win32/shell/knownfolderid)).
- **Rotation:** Python's stdlib `logging.handlers.RotatingFileHandler` rotates by size (`maxBytes`, `backupCount`) so logs cannot grow without bound ([Python docs — logging.handlers](https://docs.python.org/3/library/logging.handlers.html)).
- **Loud failures:** set the tray icon state and call `icon.notify(...)` (supported on the Windows `win32` backend, [pystray usage](https://pystray.readthedocs.io/en/latest/usage.html)); log the traceback from `sys.excepthook`/`threading.excepthook` and from pystray's `setup` thread.
- **Troubleshooting a windowed exe:** PyInstaller notes debug output with `--windowed` goes to an attached debugger (or Sysinternals DebugView), and recommends rebuilding without `--windowed` when a GUI app fails to start; build warnings are in `build\<name>\warn-<name>.txt` ([When Things Go Wrong](https://pyinstaller.org/en/stable/when-things-go-wrong.html)).
- **Paths at runtime:** don't store config/logs/backups relative to `cwd` or `_MEIPASS` (in one-file mode `_MEIPASS` is the temporary extraction folder, wiped on exit). For files next to the exe use `os.path.dirname(sys.executable)`; in a frozen app `sys.executable` is the bundled exe path ([PyInstaller — Run-time Information](https://pyinstaller.org/en/stable/runtime-information.html)).
- Optional: `--disable-windowed-traceback` disables PyInstaller's traceback dump for unhandled exceptions in windowed mode ([usage](https://pyinstaller.org/en/stable/usage.html)) — decide whether you want the default error dialog or purely log + tray notification.

---

## 4. Autostart at login without admin rights

Both mechanisms are **per-user, require no elevation, and can be created by the app itself**.

### Option A — `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` (recommended)

- Microsoft: "Use Run or RunOnce registry keys to make a program run when a user logs on. The Run key makes the program run every time the user logs on… These keys can be set for the user or the machine." The per-user key is `HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run` ([Run and RunOnce Registry Keys](https://learn.microsoft.com/en-us/windows/win32/setupapi/run-and-runonce-registry-keys)). Microsoft's Windows 11 startup support page also lists `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` as the current-user startup location ([Configure Startup applications in Windows](https://support.microsoft.com/en-us/windows/configure-startup-applications-in-windows-115a420a-0bff-4a6f-90e0-1934c844e473)).
- **Limits and cautions (Microsoft):** the value is a command line **no longer than 260 characters**; with multiple entries the run order is indeterminate; the system may **delay** Run-key and Startup-folder programs to avoid interfering with the foreground user experience; a program "should not write to the key during its execution because this will interfere with the execution of other programs registered under the key" ([Run and RunOnce Registry Keys](https://learn.microsoft.com/en-us/windows/win32/setupapi/run-and-runonce-registry-keys)). → Write the value **only when the user toggles "Start with Windows" (or on first-run opt-in)**, not on every launch.
- **App can do it with stdlib only:** `winreg.OpenKey(HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Run", 0, KEY_SET_VALUE)` + `SetValueEx(key, "TallyBackup", REG_SZ, f'"{sys.executable}"')`, and `DeleteValue` to remove ([Python `winreg` docs](https://docs.python.org/3/library/winreg.html)). `sys.executable` is the real exe path in a frozen app ([Run-time Information](https://pyinstaller.org/en/stable/runtime-information.html)). No subprocess, no COM, no admin.
- The quote the app must store is just the short exe path; keep the exe in a stable folder (e.g. `%LOCALAPPDATA%\Programs\TallyBackup\TallyBackup.exe`) so the value stays valid and well under 260 chars.
- Windows exposes startup entries through **Settings > Apps > Startup** and **Task Manager > Startup apps**, where the user can toggle an app on/off without editing the registry; Microsoft's support page describes those toggle lists and separately lists the HKCU Run location as a startup registry path ([Configure Startup applications in Windows](https://support.microsoft.com/en-us/windows/configure-startup-applications-in-windows-115a420a-0bff-4a6f-90e0-1934c844e473)).

### Option B — Startup-folder shortcut

- `FOLDERID_Startup` is a PERUSER known folder at `%APPDATA%\Microsoft\Windows\Start Menu\Programs\StartUp` ([KNOWNFOLDERID](https://learn.microsoft.com/en-us/windows/win32/shell/knownfolderid)); the support page calls it `shell:startup` (`%userprofile%\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup`) and says Startup-folder entries are managed from File Explorer (create/copy a shortcut there, delete the link to stop it) ([Configure Startup applications in Windows](https://support.microsoft.com/en-us/windows/configure-startup-applications-in-windows-115a420a-0bff-4a6f-90e0-1934c844e473)). That folder lives inside the user's roaming profile, so the app can write to it without elevation.
- **Who creates it:** a non-technical user can create it by dragging a shortcut into `shell:startup`; the app can create the `.lnk` itself via the Windows Script Host `WScript.Shell` COM object (e.g. a short `powershell.exe -NoProfile -Command "... CreateShortcut(...) ... Save()"` call with `CREATE_NO_WINDOW`). Windows PowerShell 5.1 "ships in Windows" ([What is Windows PowerShell?](https://learn.microsoft.com/en-us/powershell/scripting/what-is-windows-powershell)).
- **Trade-off:** more transparent (visible in `shell:startup`, easy to explain in a runbook, no 260-char command-line limit), but creating it requires spawning PowerShell/COM (moving parts, and an unsigned exe spawning PowerShell can look odd to security tooling), and a user "cleaning up" the Startup folder silently disables autostart. Note Microsoft's support page directs Startup-folder items to be configured in File Explorer, whereas startup entries registered with Windows appear in the Settings/Task Manager toggle lists ([support page](https://support.microsoft.com/en-us/windows/configure-startup-applications-in-windows-115a420a-0bff-4a6f-90e0-1934c844e473)).

### Verdict

**Use HKCU Run managed in-process with `winreg`, behind a checkable "Start with Windows" tray action** that reflects the actual registry state (read it at startup; write/delete only on toggle). It is the fewest moving parts, needs no elevation and no child process, survives reboots/logons, and surfaces in Windows' own startup toggle lists where a technician can inspect it. The Startup-folder shortcut is the better choice only if a visibly discoverable shortcut matters more than that; it is not required.

---

## 5. Windows Defender / SmartScreen false positives and cheapest mitigations

### What Microsoft officially says

- **SmartScreen checks downloads:** it determines whether a downloaded app/installer is potentially malicious by checking against known-malicious lists and by checking whether the file is "well known and downloaded frequently"; if not on that list, it shows a warning ([Microsoft Defender SmartScreen](https://learn.microsoft.com/en-us/windows/security/operating-system-security/virus-and-threat-protection/microsoft-defender-smartscreen/)). It explicitly **does not protect against files from internal locations or network shares** (UNC/SMB) ([same](https://learn.microsoft.com/en-us/windows/security/operating-system-security/virus-and-threat-protection/microsoft-defender-smartscreen/)).
- **Unsigned files:** SmartScreen evaluates publisher reputation (is the file signed by a known publisher?) and file-hash reputation. For an **unsigned** file, the first-download behavior is: warning — "Windows protected your PC"; the user must choose "Run anyway". Unsigned files cannot carry reputation across versions, so every new build starts at zero reputation; even signed (OV/EV) apps can warn until reputation accumulates ([SmartScreen reputation for Windows app developers](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation)).
- **If a file was downloaded:** the warning is tied to the Mark-of-the-Web (`Zone.Identifier` stream with value 3). `Unblock-File` removes that stream; the same effect is available from the file's Properties dialog ("Unblock") ([Unblock-File](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/unblock-file)). Delivering the exe by USB stick or copying it over a local network share means no Mark-of-the-Web, so no SmartScreen download prompt — though Defender and Smart App Control still apply.
- **Smart App Control (Windows 11):** "Malware, Potentially Unwanted Apps (PUA), and unknown, unsigned code are blocked by default." In **enforcement mode**, apps run only if recognized by Microsoft's app intelligence services or signed with a trusted certificate; it can be On (enforcement), Evaluation, or Off ([Smart App Control overview](https://learn.microsoft.com/en-us/windows/apps/develop/smart-app-control/overview)). Microsoft states Smart App Control "may supersede SmartScreen Application Reputation" and that "Smart App Control signature checks apply to **all executable files, not just those downloaded from the Internet**" ([SmartScreen reputation](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation)). → **Check this on the shop PC during inventory** (Settings > Windows Security > App and browser control). If it is On, an unsigned PyInstaller exe may simply be blocked; there is no "Run anyway". PyInstaller has a long-open issue tracking this exact limitation (an open issue, not a fix) ([pyinstaller#6747](https://github.com/pyinstaller/pyinstaller/issues/6747)).
- **Defender false positives:** Microsoft's guidance is that files can be incorrectly detected and should be submitted through the Microsoft Security Intelligence sample submission portal; developers can dispute a detection by submitting as a software developer and waiting for a final determination ([Address false positives/negatives](https://learn.microsoft.com/en-us/microsoft-365/security/defender-endpoint/defender-endpoint-false-positives-negatives), [Submission guide](https://learn.microsoft.com/en-us/microsoft-365/security/intelligence/submission-guide), [filesubmission portal](https://www.microsoft.com/en-us/wdsi/filesubmission)).

### How real is the risk for PyInstaller builds?

- **No official PyInstaller antivirus guidance exists in its 6.22.3 documentation** (its search index has no "antivirus" term; the FAQ covers cross-compilation, licensing and size only) ([PyInstaller docs search index](https://pyinstaller.org/en/stable/searchindex.js), [PyInstaller FAQ](https://github.com/pyinstaller/pyinstaller/wiki/FAQ)).
- **[anecdotal]** A PyInstaller user reported (Aug 2024) that a `--onefile` exe built with 6.10.0 was flagged as a trojan by Bitdefender (`Gen:Suspicious.Cloud.4...`), while a build with 5.10.1 was not ([pyinstaller#8765](https://github.com/pyinstaller/pyinstaller/issues/8765)). This is one report, not a measured false-positive rate, and it implicates third-party AV heuristics that change independently of PyInstaller.
- **Why an unsigned one-file PyInstaller app looks suspicious to heuristics:** unknown publisher, a self-extracting archive that writes executables/DLLs into `%TEMP%\_MEIxxxxxx` and runs them ([operating-mode](https://pyinstaller.org/en/stable/operating-mode.html)); if UPX happens to be on `PATH`, PyInstaller compresses collected binaries with it automatically unless `--noupx` is given ([usage — Using UPX](https://pyinstaller.org/en/stable/usage.html)). UPX-packed binaries being more likely to be flagged is **[anecdotal]** community consensus, not a Microsoft or PyInstaller statement — but `--noupx` costs nothing here.

### Cheapest mitigations, in order

1. **Build the latest 6.22.3 with `--noupx`, `--icon`, and a `--version-file`** describing the product (CompanyName/ProductName/FileDescription/FileVersion). Version resources and icons are supported build options ([usage](https://pyinstaller.org/en/stable/usage.html), [Capturing Windows Version Data](https://pyinstaller.org/en/stable/usage.html)); a properly authored binary is less generic, and `--noupx` removes one heuristic trigger. (The claim that metadata/flags reduce detection is **[anecdotal]**; it is cheap and harmless.)
2. **Deliver locally (USB copy) and avoid Mark-of-the-Web**, so SmartScreen's download prompt does not appear at all; if the exe ever arrives via browser/email, right-click → Properties → Unblock or run `Unblock-File` ([Unblock-File](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/unblock-file), [SmartScreen](https://learn.microsoft.com/en-us/windows/security/operating-system-security/virus-and-threat-protection/microsoft-defender-smartscreen/)). For a Shop PC, first check whether **Smart App Control** is enforced; if it is, unsigned builds are likely a dead end until signed (or SAC is turned off — a security trade-off, and Windows documents SAC states in Settings > Windows Security > App and browser control; Microsoft notes turning SAC off/on handling in its FAQ, not recommended as a silent workaround) ([SAC](https://learn.microsoft.com/en-us/windows/apps/develop/smart-app-control/overview)).
3. **Test on the actual shop PC (or a clean Windows 11 VM with Defender up to date) before the visit.** If Defender flags the exe, submit it through Microsoft's sample submission portal as a software developer and wait for the determination ([Submission guide](https://learn.microsoft.com/en-us/microsoft-365/security/intelligence/submission-guide)). A per-machine Defender exclusion/folder or app allowance on the shop PC is a **last resort** — it needs admin and reduces protection.
4. **Code signing — the paid escalation.** Microsoft's official code-signing comparison (Nov 2026) says:
   - **Azure Artifact Signing (formerly Trusted Signing):** Microsoft's recommended non-Store option; **$9.99/month** Basic with 5,000 signatures/month (Premium $99.99/month, 100,000 signatures), identity validation required; available to organizations in the USA/Canada/EU/UK and individual developers only in USA/Canada; signing does **not** give instant SmartScreen trust, but publisher reputation builds across consistently signed releases ([Code signing options](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options), [Artifact Signing pricing](https://azure.microsoft.com/en-us/pricing/details/trusted-signing/), [Artifact Signing overview](https://learn.microsoft.com/en-us/azure/artifact-signing/overview)).
   - **OV certificate:** typically **$150–300/year**, identity validation, private key must be on an HSM/USB token since June 2023; still warns until reputation builds ([Code signing options](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options)).
   - **EV certificate:** $400+/year; **no longer bypasses SmartScreen** — not justified solely for SmartScreen ([Code signing options](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options)).
   - **Self-signed:** behaves like unsigned for SmartScreen; unsuitable for distribution ([Code signing options](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options)).
   - Microsoft Store MSIX is re-signed by Microsoft and avoids warnings, but that is an install-based Store path, not a loose single `.exe` ([Code signing options](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options)).
   
   Because the shop is a single local machine, signing is likely overkill: SmartScreen's download warning can be avoided entirely by local delivery, and the main residual risk is Defender heuristics / Smart App Control.

### Related Defender pitfall for the cloud folder

**Controlled folder access (CFA)** blocks "untrusted" apps from modifying files in protected folders. Default protected folders include `Documents`, `Pictures`, and their OneDrive-redirected equivalents, and **CFA is disabled by default**; when enabled, an untrusted unsigned app's writes are blocked and a notification appears, and the app must be allowed through CFA in Windows Security (or by policy) ([CFA overview](https://learn.microsoft.com/en-us/defender-endpoint/controlled-folder-access-overview), [CFA configure](https://learn.microsoft.com/en-us/defender-endpoint/controlled-folder-access-configure)). → Store cloud backups in a dedicated folder outside Documents/Desktop/Pictures (e.g. `%USERPROFILE%\OneDrive\TallyBackup`), and check CFA state on the shop PC.

---

## 6. Writing to a second drive, cloud folder and Tally data path without elevation

- **Standard-user context:** "By default, both standard and administrator users access resources and execute apps in the security context of a standard user"; an app that needs an administrator token triggers a UAC consent/credentials prompt ([How UAC works](https://learn.microsoft.com/en-us/windows/security/application-security/application-control/user-account-control/how-it-works)). → Do **not** pass `--uac-admin` to PyInstaller ([usage](https://pyinstaller.org/en/stable/usage.html)); the app runs asInvoker with the user's normal token. Anything it writes must be writable by that user.
- **Keep the exe, config and logs out of admin-only locations.** Put the exe in a per-user folder such as `%LOCALAPPDATA%\Programs\TallyBackup\` and config/logs in `%LOCALAPPDATA%\TallyBackup\` (`FOLDERID_LocalAppData`, PERUSER) ([KNOWNFOLDERID](https://learn.microsoft.com/en-us/windows/win32/shell/knownfolderid)). Avoid `C:\Program Files` and `C:\` root.
- **Second drive (fixed local NTFS volume):**
  - **[observed]** On this dev machine, `icacls C:\` shows `BUILTIN\Users:(OI)(CI)(RX)` plus `NT AUTHORITY\Authenticated Users:(AD)` on the root and inherited `(OI)(CI)(IO)(M)` (Modify) on child folders — i.e. authenticated users can create a folder at the root and get Modify inside it through inheritance. This is the standard Windows system-volume ACL pattern, and default ACLs on a freshly formatted data volume must be confirmed on the shop machine with `icacls D:\`.
  - **Design for it:** create a dedicated folder (e.g. `D:\TallyBackups`) at first run and verify writability with a test file. If an admin pre-created the folder with restricted ACLs, fix it once with `icacls "D:\TallyBackups" /grant "<shop-user>:(OI)(CI)M"` ([icacls](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/icacls)) — an admin doing setup once, not the tray app elevating. Note that `%USERPROFILE%`/drive-letter assumptions can break (drive letter changed, removable drive absent), so store the configured destination path and fail loudly if it is missing or unwritable.
- **Cloud-synced folder (OneDrive):**
  - `FOLDERID_SkyDrive` is PERUSER, default `%USERPROFILE%\OneDrive` ([KNOWNFOLDERID](https://learn.microsoft.com/en-us/windows/win32/shell/knownfolderid)); the user has write access. Don't hardcode `%USERPROFILE%\OneDrive`: work/school accounts commonly use `OneDrive - <Organization>`, and Known Folder Move can redirect Documents/Desktop into OneDrive ([CFA overview](https://learn.microsoft.com/en-us/defender-endpoint/controlled-folder-access-overview)). Make the cloud folder a configurable path chosen/confirmed on first run.
  - **Files On-Demand:** enabled by default since OneDrive build 23.066; online-only files show a cloud icon and take no local space, and are downloaded on open ([Save disk space with OneDrive Files On-Demand](https://support.microsoft.com/en-us/onedrive/save-disk-space-with-onedrive-files-on-demand-for-windows)). New files the app writes locally are written to disk first and then uploaded by the OneDrive client when it is running and signed in. For restore reliability, mark the backup folder **"Always keep on this device"** or verify the file is locally available before restoring; also treat "sync not running / not signed in" as an unverified backup and surface that state.
  - Avoid writing into Documents/Desktop/Pictures (or their OneDrive redirects) if CFA might be enabled (see §5).
- **Tally data path:**
  - The backup app only **reads** Tally company data after Tally exits (standing decision in [map](../map.md)). It runs as the same logged-in user that runs Tally, so it has at least the same read access. No elevation is needed as long as the data folder is readable by that user; if Tally's data path is locked to administrators (or Tally itself is run elevated), have an admin grant read access once rather than elevating the tray app. Never write into Tally's data folders.

---

## 7. Alternatives, briefly

| Option | Primary-source facts | Fit |
|---|---|---|
| **Nuitka** (4.4.4, 2026-12-17) | Compiles Python to C; "You need a C compiler" — on Windows either the Nuitka-downloaded MinGW64 (which "does not work with Python 3.13 or higher") or Visual Studio 2022+; `--mode=onefile` exists; licensed AGPLv3 with a runtime exception ([Nuitka on PyPI](https://pypi.org/project/Nuitka/)). | Would require installing MSVC/VS Build Tools on the dev machine (extra friction) and longer builds; still unsigned, so no guaranteed AV/SmartScreen advantage. Reasonable fallback only if PyInstaller output is specifically detected and Nuitka's binary is not. |
| **PowerShell 5.1 + WinForms** | Windows PowerShell "ships in Windows" ([What is Windows PowerShell?](https://learn.microsoft.com/en-us/powershell/scripting/what-is-windows-powershell)); `System.Windows.Forms.NotifyIcon` creates a notification-area icon ([NotifyIcon docs](https://learn.microsoft.com/en-us/dotnet/api/system.windows.forms.notifyicon)); no .NET SDK needed. But PowerShell script execution policy defaults to **Restricted** on Windows client machines when all scopes are Undefined; downloaded scripts are blocked unless signed/Unblocked ([about_Execution_Policies](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies)). | No build step, but it is not a single self-contained `.exe` (needs a `.ps1` + launcher/shortcut or a third-party wrapper), fights execution policy/Mark-of-the-Web, and is harder to test/log. Not a good fit for "single exe, nothing to install". |
| **Go** (`fyne.io/systray`) | Cross-platform tray library; "this package requires cgo, so make sure you set `CGO_ENABLED=1` before building"; Windows GUI build uses `-ldflags "-H=windowsgui"` to avoid a console window ([fyne-io/systray README](https://github.com/fyne-io/systray)). | Produces a clean native single exe, but requires installing the Go toolchain **and** a C compiler on the dev machine and rewriting the app in Go. Not justified for a small Python-shop tool unless we were rewriting anyway. |

---

## 8. Exact build command shape

Run from the repo root on Windows with Python 3.13 on `PATH` (adjust paths to the actual project layout):

```bat
py -3.13 -m venv build\.venv
build\.venv\Scripts\python -m pip install --upgrade pip
build\.venv\Scripts\python -m pip install "pyinstaller==6.22.3" "pystray==0.19.5" "Pillow>=10"

:: 1) debug build first (recommended by PyInstaller)
build\.venv\Scripts\pyinstaller --noconfirm --clean --onedir --windowed ^
  --name TallyBackup ^
  --icon assets\tallybackup.ico ^
  --version-file build\tallybackup-version.txt ^
  --noupx ^
  src\tallybackup\__main__.py

:: 2) ship build: single exe -> dist\TallyBackup.exe
build\.venv\Scripts\pyinstaller --noconfirm --clean --onefile --windowed ^
  --name TallyBackup ^
  --icon assets\tallybackup.ico ^
  --version-file build\tallybackup-version.txt ^
  --noupx ^
  src\tallybackup\__main__.py
```

- Do **not** add `--uac-admin`; keep the default asInvoker manifest.
- `pystray` needs no extra flag today; if the frozen app raises a backend `ImportError`, add `--hidden-import pystray._win32` (see §2).
- `--version-file` takes a UTF-8 version-resource text file; generate a template from any exe with `pyi-grab_version`, then edit CompanyName/ProductName/FileDescription/FileVersion/ProductVersion ([usage — Capturing Windows Version Data](https://pyinstaller.org/en/stable/usage.html)). If no version resource is wanted, drop the flag.
- `--icon` loads `.ico`, or converts PNG via Pillow ([usage](https://pyinstaller.org/en/stable/usage.html)).
- `--noupx` prevents automatic UPX compression if UPX ever appears on `PATH` ([usage](https://pyinstaller.org/en/stable/usage.html)).
- Verify on a Windows 11 machine/VM without Python; confirm no console flashes, log file appears, icon/menu work, autostart toggle writes/removes the HKCU Run value, and both backup destinations are writable.

---

## 9. If this fails (fallback order)

1. **One-file exe flagged/blocked, or crashes inside the bundle:** switch delivery to the `--onedir` build — zip the `dist\TallyBackup\` folder, unzip to `%LOCALAPPDATA%\Programs\TallyBackup\`, run `TallyBackup.exe` from inside ([operating-mode](https://pyinstaller.org/en/stable/operating-mode.html)). Still no installer and no Python on the shop PC, though no longer literally one file. (This helps with one-file extraction heuristics/crashes; it will **not** bypass an enforced Smart App Control policy, which checks all executables.)
2. **Backend import error in the frozen app:** add `--hidden-import pystray._win32` (§2); test with the `--onedir` build first to read errors.
3. **Autostart blocked or the Run value ignored:** fall back to a Startup-folder `.lnk` (§4, Option B) or create it manually per Microsoft's `shell:startup` steps.
4. **SAC enforced / Defender still flags after submission:** the only durable fix is signing with a CA-trusted certificate (check Artifact Signing eligibility; otherwise OV certificate) or obtaining a per-machine allowance/exclusion from whoever administers the shop PC (§5). As a last resort the shop PC's Smart App Control can only be turned off by the machine's user — a security trade-off to raise explicitly, not a silent step.
5. **PyInstaller output still detected across builds (anecdotal risk) despite `--noupx`/metadata:** only then evaluate Nuitka (`--mode=onefile`) or a PowerShell/WinForms script; both cost more build/setup friction and do not guarantee reputation (§7).

---

## Sources

Primary sources used (all accessed 2026-12-20):

- PyInstaller changelog — https://pyinstaller.org/en/stable/CHANGES.html
- PyInstaller on PyPI / JSON metadata — https://pypi.org/project/pyinstaller/ · https://pypi.org/pypi/pyinstaller/json
- PyInstaller — What PyInstaller Does and How It Does It (onefile/onedir, console window) — https://pyinstaller.org/en/stable/operating-mode.html
- PyInstaller — Using PyInstaller (options, UPX, version file) — https://pyinstaller.org/en/stable/usage.html
- PyInstaller — Run-time Information — https://pyinstaller.org/en/stable/runtime-information.html
- PyInstaller — When Things Go Wrong — https://pyinstaller.org/en/stable/when-things-go-wrong.html
- PyInstaller FAQ (wiki) — https://github.com/pyinstaller/pyinstaller/wiki/FAQ
- PyInstaller issue #6747 (Smart App Control) — https://github.com/pyinstaller/pyinstaller/issues/6747
- PyInstaller issue #8765 (antivirus flag, anecdotal) — https://github.com/pyinstaller/pyinstaller/issues/8765
- PyInstaller hook for pystray (pyinstaller-hooks-contrib) — https://github.com/pyinstaller/pyinstaller-hooks-contrib/blob/master/_pyinstaller_hooks_contrib/stdhooks/hook-pystray.py
- pystray usage docs — https://pystray.readthedocs.io/en/latest/usage.html
- pystray on PyPI / JSON metadata — https://pypi.org/project/pystray/ · https://pypi.org/pypi/pystray/json
- pystray issue #81 (frozen exe backend import) — https://github.com/moses-palmer/pystray/issues/81
- infi.systray on PyPI — https://pypi.org/project/infi.systray/
- PySide6 on PyPI — https://pypi.org/project/PySide6/
- winotify on PyPI — https://pypi.org/project/winotify/
- Python docs — `logging.handlers` — https://docs.python.org/3/library/logging.handlers.html
- Python docs — `winreg` — https://docs.python.org/3/library/winreg.html
- Microsoft Learn — Run and RunOnce Registry Keys — https://learn.microsoft.com/en-us/windows/win32/setupapi/run-and-runonce-registry-keys
- Microsoft Support — Configure Startup applications in Windows — https://support.microsoft.com/en-us/windows/configure-startup-applications-in-windows-115a420a-0bff-4a6f-90e0-1934c844e473
- Microsoft Learn — KNOWNFOLDERID — https://learn.microsoft.com/en-us/windows/win32/shell/knownfolderid
- Microsoft Learn — Microsoft Defender SmartScreen — https://learn.microsoft.com/en-us/windows/security/operating-system-security/virus-and-threat-protection/microsoft-defender-smartscreen/
- Microsoft Learn — Smart App Control overview — https://learn.microsoft.com/en-us/windows/apps/develop/smart-app-control/overview
- Microsoft Learn — SmartScreen reputation for Windows app developers — https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation
- Microsoft Learn — Code signing options for Windows app developers — https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options
- Microsoft Azure — Artifact Signing pricing — https://azure.microsoft.com/en-us/pricing/details/trusted-signing/
- Microsoft Learn — What is Artifact Signing? — https://learn.microsoft.com/en-us/azure/artifact-signing/overview
- Microsoft Learn — Address false positives/negatives in Microsoft Defender — https://learn.microsoft.com/en-us/microsoft-365/security/defender-endpoint/defender-endpoint-false-positives-negatives
- Microsoft Learn — Submission guide (sample submission) — https://learn.microsoft.com/en-us/microsoft-365/security/intelligence/submission-guide
- Microsoft Security Intelligence — Submit a file for analysis — https://www.microsoft.com/en-us/wdsi/filesubmission
- Microsoft Learn — Unblock-File — https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/unblock-file
- Microsoft Learn — Controlled folder access overview / configure — https://learn.microsoft.com/en-us/defender-endpoint/controlled-folder-access-overview · https://learn.microsoft.com/en-us/defender-endpoint/controlled-folder-access-configure
- Microsoft Learn — How User Account Control works — https://learn.microsoft.com/en-us/windows/security/application-security/application-control/user-account-control/how-it-works
- Microsoft Learn — icacls — https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/icacls
- Microsoft Support — Save disk space with OneDrive Files On-Demand for Windows — https://support.microsoft.com/en-us/onedrive/save-disk-space-with-onedrive-files-on-demand-for-windows
- Microsoft Learn — What is Windows PowerShell? — https://learn.microsoft.com/en-us/powershell/scripting/what-is-windows-powershell
- Microsoft Learn — about_Execution_Policies — https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies
- Microsoft Learn — NotifyIcon class — https://learn.microsoft.com/en-us/dotnet/api/system.windows.forms.notifyicon
- Nuitka on PyPI (README/JSON) — https://pypi.org/project/Nuitka/
- fyne-io/systray README — https://github.com/fyne-io/systray
