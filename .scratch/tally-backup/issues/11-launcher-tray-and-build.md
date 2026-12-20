# Launcher, tray app and single-file build

Type: task
Status: open
Blocked by: 02, 03, 07, 09, 10

## Question

Wrap the snapshot engine in the thing the shop actually touches: a launcher that replaces the Tally shortcut, a tray app, and one `.exe` that needs no install.

Scope:

- **Launcher**: starts Tally, waits for it to finish (per the lifecycle research), then takes a snapshot. Handles Tally crashing rather than exiting, and never leaves a stray process behind.
- **Tray app**: icon + menu, "Backup now", "Open backup folder", "Restore latest…", status per the operator UX prototype, and the failure states from *Failure handling and catch-up*.
- **Single instance**: two launches must not produce two backups or two tray icons.
- **Packaging**: one self-contained `.exe` per the packaging research, no console window, logging to a file, and startup-at-login without admin.
- **Shortcut swap**: replace the desktop/taskbar/Start-menu Tally shortcuts with the launcher, keeping the original reachable (rename, do not delete) so a rollback is trivial.

Definition of done: on the dev machine, double-clicking the exe produces a tray icon, "Backup now" writes a verified snapshot against the fixture, and the exe runs on a machine with no Python installed.
