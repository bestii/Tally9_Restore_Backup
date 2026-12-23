# Tally Backup Sync — Two-PC Backup Transfer via Dropbox

Status: ready-for-agent

## Problem Statement

The business runs Tally.ERP 9 on two Windows PCs, Bestin and John, but only one PC is the active Tally entry machine at a time. When work moves from one PC to the other, the operator has to move a Tally backup from one PC to the other and get it back into Tally's Restore screen.

Doing that by hand is fragile and easy to get wrong:

- Tally's backup filenames differ by release (`TBK900.001` on pre-6.0, `TBK900_10000.001` on 6.0+, and possibly `.002` on a repeat backup), and Tally's Restore screen expects the original filename.
- A multi-company backup is one file, not one file per company.
- Dropbox may still be syncing a set, so files can exist but be incomplete or corrupted; restoring one silently would lose data.
- An outdated PC can upload old data after the other PC has already moved ahead, making the old data look like the "latest" backup.
- Manually browsing Dropbox, renaming files, zipping/extracting, or choosing a folder is error-prone for non-technical operators.

The operator needs to switch the active Tally machine without understanding any of this: run Tally Backup, click Upload on the current PC, click Download on the other PC, and run Tally Restore.

## Solution

Use a shared Dropbox folder as the transport between Bestin and John, with no Dropbox API, tokens, background watchers, or scheduled tasks. Each PC has a local `C:\TallySync\` setup containing a machine-specific config, a fixed `outbox` folder configured as Tally's backup destination, a fixed `restore` folder configured as Tally's restore source, local state/log/work folders, a shared PowerShell implementation, and two double-click launchers: **Upload Backup** and **Download Backup**.

- **Upload** runs after a normal Tally Backup. It checks that the local backup files are present and readable, applies a stale-upload guard against the newest Dropbox archive set, stages and hashes the files into a new immutable timestamped backup set with a `manifest.json` written last, publishes the set into Dropbox, verifies it, updates local state, and removes the uploaded files from the outbox.
- **Download** runs before a normal Tally Restore. It selects the newest published archive set by the manifest's `createdUtc`, validates every listed file's presence, size, and SHA-256, refuses if the newest set is incomplete or the restore files are locked, then stages and swaps the verified files into the local `restore` folder preserving their exact Tally filenames, updates local state, and tells the operator to restore in Tally.
- **Every action** reports a plain-language console message, exits with a success or failure code, and appends to a local activity log. Failures leave the outbox and the existing restore folder intact wherever possible.

The scripts preserve Tally's files opaquely; they never parse, merge, or rewrite Tally company data, and they never rename backup files.

## User Stories

1. As the installer, I want to configure each PC with its own machine name and display name, so that backups and messages clearly identify whether Bestin or John produced them.
2. As the installer, I want all machine-specific locations (Dropbox archive, outbox, restore, state, logs, work) kept in one config file, so that I can set up each PC without editing scripts.
3. As the installer, I want ready-made machine config templates for Bestin and John, so that copying the right template to each PC is the only per-PC configuration.
4. As the installer, I want the scripts and config copied once into a local folder outside Dropbox, so that daily operation does not depend on files inside the synced folder.
5. As the installer, I want desktop shortcuts for Upload and Download, so that the operator can run them by double-clicking.
6. As the operator, I want the script window to stay open after finishing, so that I can read the success or error message.
7. As the operator, I want setup mistakes such as a missing config or missing Dropbox folder reported clearly, so that I know what to fix before anything is moved.
8. As a shop owner, I want setup steps and daily workflow documented in a README, so that staff can follow the process without a developer.
9. As the operator on the active PC, I want to click Upload right after Tally Backup, so that my backup reaches Dropbox without browsing, renaming, or zipping files.
10. As the operator, I want Upload to find every Tally backup matching `TBK900*.0*` in the outbox, so that it works with both `TBK900.001` and `TBK900_10000.001` (and any `.002`) without knowing the Tally version.
11. As the operator, I want all matching backup files in the outbox included in one uploaded set, so that no backup file Tally produced is left behind.
12. As the operator, I want a clear "No Tally backup found" message when the outbox has no backup, so that I know to run Tally Backup first.
13. As the operator, I want Upload to retry briefly and then refuse if a backup file is still locked or being written, so that I never publish an incomplete backup.
14. As the operator, I want Upload to leave my outbox files untouched whenever it refuses or fails, so that I can retry safely.
15. As the operator, I want Upload to copy and hash files in a local staging area before writing the manifest, so that the published manifest matches the published files.
16. As the operator, I want the manifest written last and the set published atomically, so that no partially uploaded set ever appears in Dropbox as valid.
17. As the operator, I want each upload stored in a unique, timestamped set folder that is never overwritten, so that every historical backup remains available in Dropbox.
18. As the operator, I want Upload to verify files and manifest in the archive folder after publishing, so that I know the copy into Dropbox is complete before the outbox is cleaned.
19. As the operator, I want uploaded backup files removed from the outbox only after archive verification succeeds, so that the next backup is not mixed with an old one.
20. As the operator, I want Upload to record the set ID, machine name, UTC creation time, based-on set, and per-file name, size, and SHA-256 in the manifest, so that any later download can verify the set and its lineage.
21. As the operator, I want Upload to report which PC uploaded which set ID, so that I have confirmation and can compare it with the other PC.
22. As the operator, I want Upload to refuse with a clear message naming the other PC when that PC has a newer backup with different content that this PC has not downloaded, so that an outdated PC cannot hide newer work as the "latest" backup.
23. As the operator, I want Upload allowed when no Dropbox backups exist yet, when this PC is already up to date with the newest set, or when this PC itself uploaded the newest set, so that normal uploads are never blocked unnecessarily.
24. As the operator, I want Upload allowed when the other PC's newest set has identical content to my saved baseline, so that both PCs uploading the same content does not permanently block the next legitimate upload.
25. As the operator, I want the stale-upload refusal to tell me to Download and restore on this PC before uploading again, so that I know the exact recovery step.
26. As the operator, I want a run lock on each PC that prevents overlapping Upload and Download runs, so that two runs cannot corrupt the same state, outbox, or restore folder.
27. As the operator, I want the lock released automatically if a previous run was closed or crashed, so that I am not locked out after a reboot or closed window.
28. As the operator, I want a clear message when Tally Sync is already running on this PC, so that I do not start a conflicting operation.
29. As the operator on the receiving PC, I want to click Download before Tally Restore, so that the newest backup lands in the configured restore folder without manual file handling.
30. As the operator, I want Download to choose the newest archive set by the manifest's `createdUtc` with a set-ID tie-break, not folder-name text, so that the truly newest backup is selected.
31. As the operator, I want Download to ignore archive folders that do not contain a `manifest.json`, so that an in-progress upload without a published manifest never looks like a valid set.
32. As the operator, I want Download to abort if a manifest exists but cannot be read or validated, so that a partially synced manifest never causes a fallback to an older backup.
33. As the operator, I want Download to verify presence, size, and SHA-256 of every file listed in the newest manifest before touching the restore folder, so that a partial or corrupted Dropbox download is never restored.
34. As the operator, I want Download to abort without falling back to an older backup when the newest set is incomplete or mismatched, so that I never silently restore stale data.
35. As the operator, I want an explicit message that the newest backup from the other PC is still syncing or incomplete, so that I know to wait for Dropbox and click Download again.
36. As the operator, I want Download to abort with "Close Tally, then click Download again" when existing restore files are locked, so that Tally is not disturbed and no half-written restore folder is created.
37. As the operator, I want downloaded backup files staged with their exact original Tally filenames, so that Tally's Restore screen finds them by its own naming convention.
38. As the operator, I want the restore folder swapped as one complete verified set with rollback on failure, so that old and new backup files are never mixed or lost.
39. As the operator, I want Download to report the source PC, the local creation date and time, and the set ID, and tell me to open Tally Restore, so that I know which backup I am about to restore.
40. As the operator, I want a clear message when Dropbox contains no backups yet, so that I know to upload from one of the PCs first.
41. As the operator, I want Download to leave the Dropbox archive untouched, so that the other PC still has the same history.
42. As the operator, I want a multi-company backup file treated as one opaque file with its exact filename preserved, so that Tally's Restore screen can list and restore any or all companies from it.
43. As the operator, I want both directions (Bestin to John and John to Bestin) to behave identically, so that switching the active machine in either direction is routine.
44. As the operator, I want each PC's state file to remember the last uploaded and downloaded sets and the content baseline even after a reboot, so that the stale-upload guard and traceability survive restarts.
45. As the operator, I want an append-only local activity log of uploads, downloads, refusals, and failures with timestamps and machine names, so that problems can be diagnosed later without reading the Dropbox folder.
46. As the operator, I want logs, state, scripts, and staging kept outside Dropbox, so that only backup sets and manifests are shared between the PCs.
47. As the operator, I want plain-language error messages that keep existing outbox or restore files intact, so that any failure is safe to retry.
48. As the operator, I want Upload to warn and log if it cannot clean the outbox after a verified archive publish, so that I know the archive succeeded but should check the outbox before the next backup.
49. As a shop owner, I want the README and shortcut reminder to state that only one PC is the active Tally entry machine at a time, Upload after Backup, and Download before Restore, so that staff follow the safe workflow.
50. As a shop owner, I want the stale-upload refusal documented as a mandatory stop rather than something to bypass, so that newer data is not accidentally treated as outdated.
51. As a shop owner, I want backup history kept indefinitely in Dropbox in v1, so that no backup is automatically deleted.
52. As the operator, I want Download to create the restore folder on demand if it is empty or absent, so that first use or manual cleanup does not block restore.
53. As the installer, I want a setup checklist and manual test plan for real Tally/Dropbox verification, so that the workflow is proven on Bestin and John before real use.
54. As the operator, I want the scripts to work entirely against the local Dropbox desktop folder with no API keys or network calls, so that setup stays simple and offline-tolerant.
55. As the operator, I want the behavior for a second backup in a non-empty folder (overwrite `.001` or create `.002`) handled by the wildcard pattern regardless, so that the script works without knowing Tally's quirk.
56. As a support person, I want each log entry to include the failure reason and operation context, so that I can troubleshoot from the operator's log file.

## Implementation Decisions

### Runtime shape and configuration

- Two Windows 10/11 PCs (`Bestin` and `John`) running Windows PowerShell 5.1. The implementation is a shared PowerShell script with two thin `.cmd` launchers (`Upload-Backup.cmd`, `Download-Backup.cmd`). Each launcher invokes PowerShell with execution policy bypassed for that process only, passes the operation (`Upload` or `Download`), and pauses at the end so messages remain visible. The shared script itself returns an exit code (`0` for success, non-zero for refusal or failure) and never pauses.
- The shared entry point accepts an operation and an optional config-file path. When no path is given it uses the machine config at `C:\TallySync\tally-sync.config.json`. This lets tests point the real entry point at a temporary workspace without any test-only code paths inside the feature.
- No Dropbox API, tokens, network calls, background watcher, scheduled task, tray app, or auto-restore. Dropbox desktop syncing the shared archive folder is the only transport.
- Runtime layout on each PC:

```text
C:\TallySync\
  Upload-Backup.cmd             launcher
  Download-Backup.cmd           launcher
  TallySync.ps1                 shared implementation
  tally-sync.config.json        machine-specific config
  outbox\                       Tally backup destination (setup-created)
  restore\                      Tally restore source (created on demand if absent)
  state\state.json              last uploaded/downloaded set and baseline
  logs\sync.log                 append-only activity log
  work\                         temporary staging, swap, and rollback area
```

- Dropbox layout, shared by both PCs:

```text
Dropbox\TallySync\
  archive\
    <setId>\
      TBK900_10000.001          Tally-generated backup filename(s), unchanged
      manifest.json
```

- Scripts, config, state, logs, and work directories stay local and outside Dropbox. Only archive sets are shared.
- Machine config fields: `machineName` (stable lowercase identifier such as `bestin` or `john`), `displayName` (human-readable name such as `Bestin` or `John`), `dropboxArchiveDir`, `backupOutboxDir`, `restoreDir`, `stateDir`, `logDir`, `workDir`. Config templates exist for Bestin and John; the installer copies the matching template to `C:\TallySync\tally-sync.config.json`. Machine identity comes from config, never from the Windows username.
- Paths are explicit in config; no guessed Dropbox profile path. The archive path is required and must exist at run time; if it is missing or unavailable, show the Dropbox-not-found message and do nothing. `state`, `logs`, and `work` are created if absent; `restore` is created on demand during Download; a missing `outbox` is a setup error telling the operator the backup folder is missing.
- All file operations use case-insensitive plain-filename matching on Windows, and manifest file names are validated as single filenames with no path separators or traversal.

### Run locking

- Upload and Download share one per-PC lock in the local state area, acquired for the whole run. It uses an OS-enforced exclusive handle/lock so the operating system releases it automatically if the process exits, crashes, or the window is closed. A second concurrent run exits non-zero with a clear "already running" message and makes no changes.

### Backup set and manifest contract

- Manifest written last during upload, schema:

```json
{
  "schemaVersion": 1,
  "setId": "2026-12-23_153045_bestin",
  "machineName": "bestin",
  "createdUtc": "2026-12-23T15:30:45Z",
  "basedOnSetId": "2026-12-23_110000_john",
  "files": [
    {
      "name": "TBK900_10000.001",
      "size": 1234567,
      "sha256": "..."
    }
  ]
}
```

- `setId` is `<local created timestamp yyyy-MM-dd_HHmmss>_<machineName>`, using local time for operator clarity. If that folder already exists in the archive, a numeric suffix (`_2`, `_3`, ...) is appended; `setId` always equals the archive folder name and is immutable once published. `createdUtc` is the authoritative machine-readable creation time in UTC ISO-8601 with `Z`.
- `basedOnSetId` is the baseline set ID recorded in local state at upload time, or `null` if none.
- `files` lists every uploaded backup file with exact Tally filename, byte size, and lowercase hex SHA-256. File order is deterministic (sorted by name) so the same content produces the same content fingerprint across machines.
- **Content fingerprint** is derived, not stored: SHA-256 over the canonical ordered list of `(name, size, sha256)` entries from the manifest. It identifies backup content independent of who uploaded it, when, or the set ID. State stores this fingerprint as the PC's baseline; tests compare fingerprints across identical-content uploads rather than assuming a specific serialization.
- Archive history is append-only and unlimited in v1. No set is overwritten, modified, or pruned. Sets are not discovered by folder-name sorting; `manifest.json` is authoritative.

### Local state contract

- Local `state.json` records the last upload and download plus the baseline used by the stale-upload guard:

```json
{
  "schemaVersion": 1,
  "lastUploadedSetId": "2026-12-23_153045_bestin",
  "lastDownloadedSetId": "2026-12-23_110000_john",
  "baseline": {
    "setId": "2026-12-23_153045_bestin",
    "machineName": "bestin",
    "createdUtc": "2026-12-23T15:30:45Z",
    "contentFingerprint": "<sha256>"
  }
}
```

- Either last-ID field may be `null`; `baseline` may be `null` until the first successful upload or download. Any successful upload or download replaces `baseline` with that set's ID, source machine, `createdUtc`, and content fingerprint. State is written only after the corresponding archive publish verification or restore-folder swap succeeds.

### Upload flow

1. Acquire the PC lock.
2. Load and validate config, machine identity, local folders, and Dropbox archive availability.
3. Find regular files in `outbox` matching `TBK900*.0*` (case-insensitive). If none, show the no-backup message. All matching files are included in the same set; unrelated files are ignored.
4. Check every candidate is readable and not locked, with a short bounded retry (a few attempts over a couple of seconds). If still locked or unreadable, abort with the locked-file message without modifying anything.
5. Run the stale-upload guard using the newest readable archive manifest:
   - Determine the newest archive set by `(createdUtc, setId)`.
   - Allow if no archive sets exist, if the newest set was uploaded by this PC, if the newest set is not newer than this PC's baseline, or if the newest set's content fingerprint equals this PC's baseline fingerprint.
   - Otherwise — newest set is from the other PC, newer than this PC's baseline or this PC has no baseline, and its content differs — refuse with the stale-upload message naming the other PC (human name derived by title-casing `machineName`, e.g. `john` → `John`) and do not touch the outbox.
   - The guard is a workflow guard, not proof that a Tally restore happened and not a data merge.
6. Copy all candidate files into a fresh local `work` staging folder, compute size and SHA-256 from the staged copies, and detect if a source file changed size/timestamp during the copy; if so, treat as still being written and abort with the locked/incomplete message.
7. Write `manifest.json` into staging last, after all files are staged and hashed.
8. Publish the complete staging folder into the archive under the unique `setId` without exposing partial content inside `archive`: move/rename when on the same volume; otherwise copy to a temporary sibling outside `archive` on the destination volume and rename into `archive`. Never overwrite an existing set; retry with a suffixed ID if needed.
9. Verify the published archive folder contains the manifest and every listed file with matching size and SHA-256. If verification fails, remove only the newly published set, leave the outbox untouched, log the failure, and show the generic failure message pointing to the log.
10. After verification, update `state.json` (`lastUploadedSetId` and baseline) and delete the uploaded files from the outbox (only the files included in this set, leaving unrelated files and any newly appeared backup untouched). If cleanup fails, keep the published set and state update, show a warning that the outbox could not be fully cleaned, and log it.
11. Report success with display name and set ID, e.g. "Uploaded backup from Bestin: 2026-12-23_153045_bestin. Dropbox is syncing to the other PC." Log success.
12. On any failure or refusal before publish verification completes, leave outbox contents untouched, clean up staging best-effort, and leave archive history unchanged except cleanup of the run's own unpublished/failed new set.

### Download flow

1. Acquire the same PC lock.
2. Load and validate config, machine identity, local folders, and Dropbox archive availability.
3. Scan immediate subfolders of `archive`. Folders with no `manifest.json` are ignored as not yet published. If any `manifest.json` exists but cannot be parsed/validated as a supported schema, abort with the incomplete-newest message rather than falling back to another set. Otherwise choose the set with the newest `createdUtc`, tie-breaking by `setId` (ordinal). If no published set exists, show the no-backups message.
4. Validate the selected manifest's files: every listed file must exist in the set folder, have the exact listed size, and match the listed SHA-256 (case-insensitive). File names must be plain filenames. Any missing, extra-missing, wrong-size, or wrong-hash listed file aborts with the incomplete-newest message naming the source PC; never fall back to an older set.
5. Check existing files in `restore` are not locked by opening them for exclusive access; if any is locked, abort with the close-Tally message. All pre-swap checks happen before touching `restore`.
6. Stage only the manifest-listed files into a clean local `work\restore.new`, preserving exact original filenames, then re-verify staged sizes and hashes.
7. Swap: rename the existing `restore` folder aside as a rollback copy (or move its contents), rename the staged folder into place, verify the final restore folder, then delete the rollback copy. If rename is not possible, use a clear-and-copy approach with rollback from the preserved previous contents. On any swap failure, put the previous restore contents back and show the generic failure message pointing to the log.
8. After a successful swap, update `state.json` (`lastDownloadedSetId` and baseline).
9. Report success with source display name, local-time formatted creation date/time (e.g. "23 Dec 2026 6:15 PM"), set ID, and instruction to open Tally Restore. Log success.
10. Leave the Dropbox archive unmodified. A failed validation or lock check leaves existing restore contents untouched.

### Tally-specific behavior

- Tally.ERP 9 Release 6.0+ writes `TBK900_10000.001` (the 5-digit part can vary), pre-6.0 writes `TBK900.001`; the wildcard `TBK900*.0*` covers both plus possible `.002` increments or extra files.
- Multi-company backup is a single file containing all selected companies; Tally's Restore screen lists the companies inside it. The scripts treat backup files as opaque byte streams and preserve filenames exactly, never renaming or interpreting contents.
- The scripts use Tally's normal Backup and Restore screens; they never access live `.900` company folders, never auto-restore, and never require Tally to be closed to run the script except that Tally must not hold the relevant backup/restore files locked.

### Error messages and logging

- User-facing messages are plain language and match these situations:

| Situation | Message shown |
| --- | --- |
| No files in outbox | "No Tally backup found. Run Tally Backup first, then click Upload again." |
| Backup file locked/incomplete | "The backup file is still being written or open. Close Tally and try Upload again." |
| Dropbox archive folder missing/offline | "Dropbox folder not found. Make sure Dropbox is running and the TallySync folder is available offline." |
| Other PC has newer backup | "<OtherPC> has a newer backup. Click Download, restore it in Tally, then upload again." |
| Newest Dropbox set incomplete/mismatched/unreadable | "The newest backup from <OtherPC> is still syncing. Wait for Dropbox to finish, then click Download again." |
| No Dropbox backups | "No backup found in Dropbox yet. Upload a backup from one of the PCs first." |
| Tally holds restore files | "Close Tally, then click Download again." |
| Another run already active | "Tally Sync is already running on this PC. Wait for it to finish, then try again." |
| Missing outbox folder | "Backup folder not found at <path>. Check Tally's backup destination and try again." |
| Invalid/missing config | "Tally Sync is not set up correctly. Check C:\TallySync\tally-sync.config.json." |
| Unexpected copy/verify/swap failure | "Backup transfer failed. Your existing files were kept. See C:\TallySync\logs\sync.log." |
| Upload succeeded but outbox cleanup failed | "Backup uploaded, but old files could not be removed from the outbox. Check C:\TallySync\outbox before the next Tally Backup. See C:\TallySync\logs\sync.log." |

- Every run appends a line/entry to local `logs\sync.log` with timestamp, machine name, operation, outcome (success/refusal/failure), set ID when known, user-facing message, and technical error detail on failure. Logs are never stored in Dropbox and are append-only in v1 (no automatic rotation/pruning).

### Documentation and setup

- README covers: one-time setup per PC (install/sign into Dropbox, ensure `TallySync` available offline, copy scripts/config, create folders and desktop shortcuts, set Tally backup destination to `C:\TallySync\outbox` and restore source to `C:\TallySync\restore`, run the manual test plan), daily switching steps in both directions, the three workflow rules (only one active Tally entry PC; never bypass the stale-upload refusal; Upload after Backup and Download before Restore), and the error-message meanings.
- The workflow guard detects only that the other PC is ahead; it cannot prove the operator restored after Download. This limitation is documented.
- Manual verification on real PCs uses the plan's nine scenarios: single upload/download both directions, multi-company backup, stale guard, offline/incomplete Dropbox, locked restore file, duplicate content, restart/state persistence, and clean outbox/repeated backup filename behavior.

## Testing Decisions

- **Good test:** exercises observable behavior only — exit code, user-facing message, archive sets and manifest contents, outbox contents, restore folder contents, state fields, and log entries. It never imports or calls internal script functions, mocks internals, or asserts on implementation structure. A test passes only if the feature's public contract changes for the reason the test describes.
- **Single seam (approved):** the shared PowerShell entry point invoked exactly as the `.cmd` launchers invoke it, with an operation (`Upload` or `Download`) and an optional config-file path. Every runtime directory in that config points into a fresh temporary workspace, with one shared temporary folder playing the role of the PCs' Dropbox archive. The two `.cmd` wrappers are thin untested shims; their manual smoke check is double-clicking on a real PC.
- **How the seam simulates the world:** filesystem fixtures and child processes only. Two machine configs (Bestin/John) share one temp Dropbox archive. Other-PC uploads come from invoking the same entry point with the other config, or from seeding archive sets/manifests with controlled `createdUtc` and hashes. Partial Dropbox sync is simulated with a manifest present but files missing/wrong size/wrong hash, or with malformed manifest JSON. Offline Dropbox is a config pointing to a nonexistent archive directory. Locked backup/restore files are simulated by a helper holding an exclusive file handle. Overlapping runs are simulated by launching two child processes or a helper holding the lock. Identical-content uploads are verified by running both configs on the same outbox content and comparing the derived fingerprints.
- **Modules covered:** the single seam covers config loading/validation, run locking, outbox discovery and readability checks, stale-upload guard and baseline updates, staging/manifest hashing/writing, atomic publish and destination verification, outbox cleanup, archive scanning/newest-set selection, manifest and file validation, restore lock check, stage-and-swap with rollback, state persistence, all user-facing messages/exit codes, and logging. No internal module needs its own seam.
- **Prior art:** none in this repository — it is greenfield (the previous effort's notes and issues were removed). The behavioural prior art is the manual test plan in `PLAN.md`, whose automatable scenarios map to entrypoint tests: upload→download round trip in both directions; multi-file open set preserved verbatim; stale guard refusal and every allow case (no sets, own newest, baseline up to date, identical content); offline archive and incomplete newest set with no fallback; locked outbox file and locked restore file; failed archive verification leaving outbox intact; failed swap leaving restore intact; lock contention; state/log persistence across separate process invocations. The test harness is a standalone PowerShell test script using only Windows PowerShell 5.1 built-ins, no Pester or external modules required, creating and cleaning temp workspaces per test, with a command-line invocation that exits non-zero if any test fails. Real Tally company opening, real Dropbox syncing latency, and `.002`/overwrite filename quirk remain manual on-site checks using the plan's test plan and are recorded after verification.

## Out of Scope

- Automatic merging of changes made on both PCs, conflict resolution, or any data replication while both PCs are in use.
- Automatic scheduled backups, background watchers, Task Scheduler, tray apps, or auto-start at login.
- Dropbox API integration, OAuth, tokens, keys, or direct cloud calls.
- Encryption, password management, or restoring password-protected Tally/TallyVault backups.
- Automatic pruning or retention limits on the Dropbox archive (history stays unlimited in v1).
- Automatic restore into Tally; the operator always uses Tally's Restore screen.
- Reading, parsing, modifying, or validating Tally company data (`.900` files, live data folders, custom TDLs, `tally.ini`, licence files).
- Auto-detecting whether Tally is running or waiting for Tally to exit.
- GUI dialogs/tray UI beyond the console window (popups are not in v1).
- Proving that a Download was followed by a Tally Restore, or enforcing "one active PC" beyond the stale-upload refusal.
- Supporting platforms other than Windows 10/11 with Windows PowerShell 5.1.
- Supporting more than the two configured PCs (`Bestin` and `John`) in v1.

## Further Notes

- Assumptions to confirm during setup/first on-site test: Dropbox desktop app installed, signed into the same account, and `TallySync` set available offline on both PCs; the exact Dropbox shared folder path entered in each machine config; Tally's backup destination and restore source can each be pinned once to `C:\TallySync\outbox` and `C:\TallySync\restore`; the operator is signed into the Windows account where Dropbox runs; `C:\TallySync\` is local and outside Dropbox; backups remain in Dropbox indefinitely in v1.
- On-site verification must record the exact backup filename Tally produces on the actual PCs (expected `TBK900_10000.001` on Release 6.0+, `TBK900.001` on pre-6.0), whether a second backup into a non-empty folder overwrites `.001` or increments to `.002`, and whether Tally's Restore screen restores a Release 6.x `TBK900_xxxxx.001` file directly from the `restore` folder without renaming. Both filename patterns and increments are already handled by the `TBK900*.0*` wildcard and outbox cleanup; these checks confirm the assumption rather than drive new code.
- Multi-company behavior is confirmed from official Tally.ERP 9 documentation: selecting multiple companies writes one combined backup file, and Tally's Restore screen lists the companies within it. Operators should run one Backup selecting all needed companies, then one Upload.
- Switching workflow to document in README and shortcut reminder — Bestin to John: (1) on Bestin run Tally Backup selecting the company/companies; (2) click Upload on Bestin; (3) wait for Dropbox to finish syncing; (4) click Download on John; (5) run Tally Restore on John selecting the company/companies and restore; (6) John is now the active machine. John to Bestin repeats the same steps with names reversed.
- One-time setup checklist for the installer: install/sign into Dropbox and mark `TallySync` offline on both PCs; copy scripts/config into `C:\TallySync\` with the correct machine template; create `outbox`, `restore`, `state`, `logs`, `work`; configure Tally backup destination and restore source; add Upload/Download desktop shortcuts; run the manual test plan before real use.
