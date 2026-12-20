# Research: Tally ERP 9 process lifecycle for the exit launcher

- **Ticket:** [02 — Tally ERP 9 process lifecycle for the exit launcher](../issues/02-erp9-process-lifecycle.md)
- **Date:** 2026-12-20
- **Scope:** how `tally.exe` runs/restarts/exits on Windows, and the single reliable wait condition a launcher should use before starting a backup.
- **Documentation honesty note:** Tally Solutions does **not** publish a Windows process-tree specification for Tally.ERP 9. Every claim below is tied to either official TallyHelp docs, Microsoft Win32 docs, or explicitly labelled **[medium]** / **[unverified on live ERP 9]** with an empirical test procedure in §5 to confirm on the shop machine.

---

## Recommendation

**Wait condition: poll until zero `tally.exe` processes exist (matching the Tally install path where possible) AND maintain a short quiet period (e.g. 5 seconds with zero `tally.exe` processes and zero sharing locks on the company `.900` files).**

Do **not** simply wait on the single `PROCESS_INFORMATION` / `Popen.wait()` handle of the `tally.exe` process the launcher started.

**Why:**
1. Official Tally documentation confirms **Tally can restart itself** on configuration/licensing changes (so the original PID can exit while a new `tally.exe` immediately replaces it).
2. Official Tally documentation confirms **multiple instances of Tally.ERP 9 can run concurrently** on the same computer (so the user closing the launched window does not mean no other `tally.exe` is still editing the same company folder).
3. Waiting for a window handle fails if Tally runs headless, shows a crash dialog, or outlives its main window while flushing data.

**Fallback:** If the user bypasses the launcher (e.g., taskbar pin or Start menu), or the launcher exits unexpectedly, the **tray app itself** keeps a low-frequency background check / manual **"Backup now"** button and also triggers a **catch-up check** when the tray app starts or the launcher runs next — refusing to back up whenever any `tally.exe` is still running (exact UX decided in [07 — Failure handling and catch-up](../issues/07-failure-handling-and-catch-up.md)).

---

## 1. Findings

| Question | Finding | Confidence | Source |
|---|---|---|---|
| Executable name | Main client executable is `tally.exe`. | **[high]** | [Tally.ERP 9 Licensing FAQ #23](https://help.tallysolutions.com/article/Tally.ERP9/Licensing/licensing-faq.htm), [TallyPrime Server FAQ](https://help.tallysolutions.com/?s=tally.exe+command+line+multiple+instances) |
| Can Tally restart/relaunch itself? | **Yes.** Official docs explicitly reference restarts: *"Restart Tally.ERP 9 to apply the changes?"* on licensing changes, and Command Line Parameters warn that `/PREACTION` and `/POSTACTION` *"are not executed each time the Tally application is restarted, due to the change in configuration settings."* | **[high]** | [Tally.ERP 9 Licensing FAQ #21](https://help.tallysolutions.com/article/Tally.ERP9/Licensing/licensing-faq.htm), [Command Line Parameters](https://help.tallysolutions.com/tally-developer-command-line-parameters/) |
| Can multiple instances run at once? | **Yes.** *"Yes, you can use any number of Tally.ERP 9 instances in the same computer."* | **[high]** | [Tally.ERP 9 Licensing FAQ #12](https://help.tallysolutions.com/article/Tally.ERP9/Licensing/licensing-faq.htm) |
| Separate background service | Licensing uses **Tally Gateway Server** (`Tallygatewayserver.exe`), a separate Windows service that keeps running when `tally.exe` closes. **Do not wait for `Tallygatewayserver.exe` to exit** — it stays up persistently. | **[high]** | [Tally.ERP 9 Licensing FAQ #9, #10](https://help.tallysolutions.com/article/Tally.ERP9/Licensing/licensing-faq.htm) |
| Does `tally.exe` spawn child processes during normal use (company load, report viewer, online features)? | Not documented by Tally Solutions. Only `tally.exe` and `Tallygatewayserver.exe` are named in official docs; external browser/print spooler/PDF viewer may launch separately for printing or web links. | **[unverified on live ERP 9]** | Official docs silent; verify in §5 |
| Process state after normal close vs. crash vs. Task Manager kill | Not documented by Tally Solutions. Windows error reporting (`WerFault.exe`) may briefly run on crash, and `tally.exe` may take 1–3 s after its window disappears to flush data files. | **[medium]** | Verify timing and leftover `.TSF` files in §5 |
| Cracked-build caveat | Since the shop runs an unofficial/cracked ERP 9 build, a loader/patch wrapper or modified launcher EXE could spawn `tally.exe` and exit immediately. The launcher **must** watch `tally.exe` directly, not assume the target shortcut's EXE stays alive. | **[medium]** | Standing project context |

---

## 2. Comparison of wait primitives

| Primitive | How it works | Failure modes | Verdict |
|---|---|---|---|
| **Single PID wait** (`Popen.wait()` / `WaitForSingleObject` on launched handle) | Waits until the exact spawned process exits | Breaks if Tally restarts itself on config/licence change; breaks if a wrapper/loader spawns `tally.exe` and exits; breaks if a **second** `tally.exe` instance is open on the same data | **Reject as sole condition** |
| **Main window wait** (`IsWindow` / `WM_CLOSE` / window title poll) | Waits until Tally's window disappears | Breaks if Tally minimizes to nowhere, displays a modal error/crash dialog, or keeps writing `.900`/`.tsf` files after closing its window | **Reject** |
| **Process-absence + quiet window + lock probe** | 1. Wait until the launched `tally.exe` starts (grace window, e.g. 30 s, in case launcher hit a wrapper).<br>2. Poll every 1–2 s until **zero** `tally.exe` processes remain (match executable name; optionally filter by install path if multiple Tally versions exist).<br>3. Require **5 s consecutive absence** (catches self-restarts).<br>4. Verify no sharing violation (`ERROR_SHARING_VIOLATION`) when opening `Company.900`/`Manager.900`/`TranMgr.900` for read. | Tiny risk: if a *totally separate* Tally install on the same PC is open, name-only matching waits until it closes too (safe bias — avoids copying mid-session). If Tally stays hung as a zombie after closing its window, backup correctly waits rather than corrupting data. | **RECOMMENDED** |

Note: use `CreateToolhelp32Snapshot` / `psutil` (or `tasklist` / Win32 API) to enumerate running processes — **do not** require admin rights to list `tally.exe` in the same user session. (In Windows, standard users can enumerate process names in their session; checking full executable path of an *elevated* process from a non-elevated launcher can fail with Access Denied — so treat name match `tally.exe` as sufficient if path lookup fails.)

---

## 3. Known pitfalls

1. **UAC elevation mismatch.** If Tally.ERP 9 is configured to "Run as administrator" (as Tally's own Licensing FAQ #23 suggests for licensing tasks) and the launcher runs non-elevated (`asInvoker`), querying the elevated `tally.exe` full path or waiting on its handle with `PROCESS_SYNCHRONIZE` can fail with `ACCESS_DENIED`. Falling back to process-name enumeration avoids silently treating Tally as closed. Even better: check whether the shop's Tally shortcut has "Run as administrator" enabled during [Inventory the shop machine](../issues/04-inventory-shop-machine.md).
2. **RDP / Tally Virtual User (TVU) sessions.** Tally.ERP 9 Release 6.6.1+ tracks RDP/virtualized sessions as TVU ([Licensing FAQ #2](https://help.tallysolutions.com/article/Tally.ERP9/Licensing/licensing-faq.htm)). If another Windows user session on the same PC runs `tally.exe`, a process-name check across all sessions (via `CreateToolhelp32Snapshot` / `tasklist`) sees it — good, because both sessions touch the same company folder.
3. **Antivirus real-time scan.** AV scanning `tally.exe` or `.900` files right after Tally closes can briefly hold a sharing lock (Error Code 32). The read/lock probe should retry briefly (e.g., 3–5 attempts over 10 s) before failing with a clear "file still locked" message.
4. **Process outliving its window.** If the user clicks Close and immediately shuts down Windows, the launcher may not have time to complete the backup before shutdown. (Covered by catch-up logic in ticket 07 — next run notices no backup happened for the session.)
5. **Launcher invoked when Tally is *already* running.** If the user double-clicks the desktop shortcut a second time to open a second Tally window, two launchers must not race to run two backups or fight over the same lock. A single-instance mutex on the backup runner (or handing off to the tray app) prevents this.
6. **Tally self-restart window.** If the 5-second quiet period is too short for a slow PC to respawn `tally.exe` after a config change, the lock probe provides a second guard; and if the backup takes a sharing violation, it must abort cleanly and re-enter waiting (not save a partial snapshot).

---

## 4. Concrete launcher algorithm

```text
1. Ensure tray app / backup coordinator is reachable (or acquire single-instance mutex).
2. Record initial state: is tally.exe already running?
3. Start the real Tally target (exe + original shortcut args + working directory).
4. Wait up to 30 s for at least one tally.exe process to exist (covers slow start / wrapper).
   - If the launched command fails immediately with an error, notify user loudly and exit.
5. Loop every 2 s:
   - Count all running processes named "tally.exe" (case-insensitive).
   - If count > 0: reset quiet timer.
   - If count == 0 and quiet timer >= 5 s:
       - Probe read-open (sharing check) on *.900 in configured Data folder (retry up to 10 s on WinError 32).
       - If still locked: log and continue waiting (or abort with loud warning after timeout).
       - Otherwise: break -> trigger snapshot!
6. Run snapshot engine (re-checking tally.exe == 0 before starting and aborting cleanly if tally.exe reappears mid-copy).
```

Note: Step 6's mid-copy check handles the case where a user closes Tally and immediately reopens it before copying finishes.

---

## 5. Empirical test procedure (run on the shop machine)

Because Tally.ERP 9's exact child-process tree and exit timing are not officially published, run this 10-minute test during [Inventory](../issues/04-inventory-shop-machine.md) / [On-site verification](../issues/13-on-site-verification.md):

1. **Snapshot processes before launch:**
   ```powershell
   Get-Process | Where-Object { $_.Name -match 'tally' } | Select-Object Id,Name,Path,StartTime
   ```
   (Confirm whether `tallygatewayserver` is running; note its name and ignore it in the exit condition.)
2. **Check whether Tally runs elevated:**
   Inspect the real Tally shortcut → Properties → Compatibility / Advanced ("Run as administrator").
3. **Launch Tally via its real shortcut**, open a company, wait 10 seconds, then run:
   ```powershell
   Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'tally' } | Select-Object ProcessId,ParentProcessId,Name,ExecutablePath,CommandLine
   ```
   Record every PID/parent/path. Also check if opening a report, print preview, or company spawns any child process.
4. **Test self-restart** (only if safe — e.g., harmless F12 option that asks to restart): watch whether PID changes and how many seconds elapse between old PID exiting and new PID appearing. Confirm 5 s quiet window covers it (increase if needed).
5. **Test normal close:** close Tally, immediately poll every 500 ms for 15 s:
   ```powershell
   1..30 | ForEach-Object { "$(Get-Date -f HH:mm:ss.fff) tally=$(@(Get-Process tally -ErrorAction SilentlyContinue).Count)"; Start-Sleep -Milliseconds 500 }
   ```
   Record how long `tally.exe` remains alive after the window vanishes. Also check whether any `.TSF` files remain or change timestamps.
6. **Test crash / Task Manager kill:** kill `tally.exe` via Task Manager while a company is open; repeat the poll and check whether any child/zombie process (or `WerFault.exe`) stays behind holding locks on `.900` files.
7. **Test second instance:** verify whether launching the shortcut twice starts two `tally.exe` processes and whether closing just one leaves the other running (confirming our count-all-`tally.exe` rule is needed).

---

## Sources

Primary sources (all accessed 2026-12-20):

- TallyHelp — Tally.ERP 9 Licensing FAQ (#2 TVU/RDP, #9/#10 Tally Gateway Server, #12 multiple instances, #21 restart prompt, #23 UAC/Run as administrator) — https://help.tallysolutions.com/article/Tally.ERP9/Licensing/licensing-faq.htm
- TallyHelp — Command Line Parameters (`/PREACTION`, `/POSTACTION`, Tally restart behaviour) — https://help.tallysolutions.com/tally-developer-command-line-parameters/
- TallyHelp — TallyPrime Server FAQ (`tally.exe` process identification) — https://help.tallysolutions.com/?s=tally.exe+command+line+multiple+instances
