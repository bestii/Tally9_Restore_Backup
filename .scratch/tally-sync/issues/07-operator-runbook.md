# 07: Operator README, setup checklist, and manual verification runbook

**What to build:** An installer or shop operator can set up Bestin and John from the README alone, switch the active Tally PC in either direction, understand every console message, and verify the workflow on the real PCs before daily use. The documentation reflects the final shipped behavior and the limits of the stale-upload guard.

**Blocked by:** 01 Upload a Tally backup into the Dropbox archive; 02 Download the newest archive set into the restore folder; 03 Upload refusal, retry, and publish hardening; 04 Download validation and restore safety; 05 Stale-upload guard with content baseline; 06 Per-PC run lock

**Status:** ready-for-agent

- [ ] README includes a one-time setup checklist for each PC: install/sign into Dropbox and make `TallySync` available offline, copy scripts and the matching Bestin/John config, create runtime folders, add desktop shortcuts for Upload and Download, set Tally's backup destination to the outbox and restore source to the restore folder, and run the manual test plan before real use.
- [ ] README documents the exact daily switching steps in both directions (Bestin to John and John to Bestin): Tally Backup, Upload, wait for Dropbox to sync, Download on the other PC, Tally Restore, and that the receiving PC is now the active machine.
- [ ] README states the workflow rules prominently: only one PC is the active Tally entry machine at a time; never bypass the stale-upload refusal; always Upload after Backup and Download before Restore; the guard is a workflow check, not proof of a Tally restore and not a data merge.
- [ ] README explains the console messages, exit/refusal behavior, where the local log lives, that backup archive history is unlimited in v1, that backups are preserved as opaque Tally files with exact filenames, and why multi-company backups are single files.
- [ ] README includes the nine-scenario manual test plan (single upload/download both directions, multi-company, stale guard, offline/incomplete Dropbox, locked file, duplicate content, restart persistence, clean outbox/repeat backup) and a place to record on-site answers: exact Tally backup filename on each PC, whether a second backup overwrites `.001` or creates `.002`, and whether Tally restores a Release 6.x `TBK900_xxxxx.001` file directly from the restore folder without renaming.
- [ ] README explains how to run the standalone automated test harness and what a passing run means; no fictional features or unimplemented behavior are documented.
