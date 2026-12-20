# Tally ERP 9 process lifecycle for the exit launcher

Type: research
Status: resolved
Blocked by: none

## Question

When a user launches and uses Tally ERP 9 on Windows, what process(es) actually run — and how can a small launcher reliably know the user has *finished* with Tally?

Specifically:

- Is it a single `tally.exe` for the whole session, or does it spawn children, or **relaunch itself** (e.g. on company load, report viewer, online features, licence/activation state changes)?
- What does the process tree look like after the user closes the window, versus after a crash, versus after a force-kill from Task Manager?
- Can multiple instances run at once, and does that change the answer?
- What is the reliable wait primitive: wait on the process handle, wait on the window, poll for absence, or something else? What are the failure modes of each?
- Any known pitfalls: UAC elevation, RDP sessions, Tally running as a service, antivirus interference, the process outliving its window.

Deliverable: a findings file recommending **one** wait condition the launcher should use, with the fallback for when that condition is unreliable, each claim cited.

## Answer

- **Recommended wait condition:** Do **not** wait solely on the spawned process handle or window. Official Tally docs confirm both that **Tally can restart itself** on config/licensing changes and that **multiple `tally.exe` instances can run simultaneously** on the same PC. Instead:
  1. Launch the real Tally target (and ignore `Tallygatewayserver.exe`, which stays running as a service).
  2. Wait up to 30 s for at least one `tally.exe` to appear (covers slow startup / cracked-build wrapper EXE).
  3. Poll every 2 s until **zero** `tally.exe` processes exist across the system for **5 consecutive seconds** (catches self-restarts and second instances).
  4. Probe read-open on `*.900` files in the Data folder (retrying briefly on WinError 32 / AV scan locks) before triggering backup. Re-check `tally.exe == 0` right before copying and abort cleanly if it reappears.
- **Fallback:** When staff bypass the shortcut (taskbar/Start menu) or shut down Windows before backup completes, the tray app provides a manual **"Backup now"** button and a catch-up check on next start — always refusing to copy while any `tally.exe` is alive.
- **Key pitfalls:** UAC elevation mismatch (fall back to process-name matching if path inspection gets `ACCESS_DENIED`), TVU/RDP sessions running another `tally.exe`, AV scanning locks, and double-clicking the shortcut twice (guard with single-instance mutex).
- **Empirical test (run on shop machine):** See §5 of the research file for the 10-minute PowerShell checklist verifying child processes, elevation, self-restart gap, normal close vs. Task Manager kill timing, and multi-instance behaviour.

Full findings, algorithm, and citations: [research/02-erp9-process-lifecycle.md](../research/02-erp9-process-lifecycle.md).
