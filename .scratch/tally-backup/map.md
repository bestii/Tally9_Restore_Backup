# Map — Tally ERP 9 backup/restore tool

Effort slug: `tally-backup` · Tracker: local markdown · Charted: 2026-12-20

## Destination

A working backup/restore tool **installed and verified on the shop machine**: a no-install tray app that snapshots Tally ERP 9 company data when Tally exits (and on demand), keeps versioned snapshots on a second drive plus a cloud-synced folder, and restores the latest snapshot behind a deliberate confirmation — shipped with a one-page runbook a non-technical operator can follow.

Reaching it means two things: someone at the shop can answer "is my data safe?" without asking a developer, and a real restore has been proven by opening the restored company in Tally.

## Notes

**Domain.** Tally ERP 9 on a Windows shop PC, single machine, non-technical staff. The books live in per-company folders under the configured Data path (`.900`-family files). Config, custom TDLs and licence live *outside* those folders and are **detected and reported, never included**.

**Execution is carried into this map.** Unlike wayfinder's default (decisions only), this effort's tickets include build and on-site verification work — the map ends in a running, verified tool.

**Standing decisions (settled while charting).**

- Destination: working tool + runbook.
- Tally **ERP 9**, not TallyPrime. There is no built-in scheduled backup to defer to.
- Runs **on the Tally machine**. The dev machine has no Tally, so verification is two-stage: simulate here, verify on site.
- Trigger: **on Tally exit**, plus a manual "Backup now". Never copy while Tally is open — it locks its company folders, and a half-written `.900` is worse than no backup.
- Scope: **company data only**. Custom TDLs, `tally.ini` and licence files are **inventoried into a manifest** so the gap is visible, not silently dropped.
- Storage: versioned snapshots on a **second drive**, plus a second copy into a **cloud-synced folder**.
- Restore: **latest snapshot only**, behind a large confirmation. Older snapshots are owner-only.
- Runtime: a **single self-contained `.exe`**, nothing to install.
- Operator: shop staff. Near-zero friction, loud failures.

**Skills to consult.** `research` for AFK tickets; `grilling` + `domain-modeling` for decision tickets; `prototype` for *Operator UX: tray states and restore confirmation*.

**Refer by name.** Every ticket is referred to by its title, never a bare number.

## Decisions so far

<!-- empty at charting; append one line per resolved ticket -->

- [Tally ERP 9 on-disk layout and safe-copy rules](issues/01-erp9-disk-layout.md): Copy all non-`.tsf` files from each 5-digit company folder (`Company.900`, `CmpSave.900`, `Manager.900`, `TranMgr.900`, `LinkMgr.900` + any release-specific files), exclude `*.tsf`, discover Data path via app config → `tally.ini` → default `C:\Users\Public\Tally.ERP9\Data`, and flag `<= 1 KB` `Manager.900`/`TranMgr.900` as corrupt.
- [Tally ERP 9 process lifecycle for the exit launcher](issues/02-erp9-process-lifecycle.md): Poll until zero `tally.exe` processes exist (ignoring `Tallygatewayserver.exe`) for a 5 s quiet window, then probe `.900` locks; single-PID wait fails on self-restarts and multiple instances.
- [Packaging a single-file tray .exe on Windows with Python 3.13](issues/03-tray-exe-packaging.md): Ship PyInstaller `6.22.3` `--onefile --windowed --noupx` with `pystray` + Pillow, file logging under `%LOCALAPPDATA%\TallyBackup\logs\`, `HKCU\...\Run` autostart via `winreg`, USB delivery to avoid SmartScreen Mark-of-the-Web, and `--onedir` fallback.

## Not yet specified

- **Autostart and reboot behaviour** — how the tray app starts at login, survives a reboot, and what it shows when it has never run.
- **Cloud sync edge cases** — sync paused, account signed out, quota full, online-only placeholder files, two machines writing the same folder.
- **Snapshot format versioning and tool upgrades** — how a snapshot written by an older build is read by a newer one.
- **Stale-backup guard** — whether Tally's launch is intercepted when the last good backup is N days old, and what N is.

## Out of scope

- **Backing up config, custom TDLs, `tally.ini` or licence files.** Detected and reported only, ruled out by the scope decision. Revisit as a new effort if the gap report shows the shop depends on custom TDLs.
- **Copying while Tally is open** (VSS, shadow copies, live replication). Ruled out by the trigger decision.
- **Restoring onto different hardware / machine migration.** This effort restores in place.
- **TallyPrime support, or ERP 9 builds other than the one verified on site.**
