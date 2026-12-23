# Tally Backup Sync Plan — Bestin ↔ John

**Status:** Draft for review — no implementation yet

## 1. Goal

Provide a simple, reliable, two-way backup transfer between two Windows PCs using Tally's normal Backup/Restore screens and Dropbox.

- **PC 1:** `Bestin`
- **PC 2:** `John`

The user only ever needs to:

1. On either PC: do a normal Tally **Backup**.
2. Click **Upload**.
3. On the other PC: click **Download**.
4. Do a normal Tally **Restore**.

No manual file browsing, renaming, zip extraction, or Dropbox navigation is required by the user.

## 2. Key Decisions

| Decision | Choice |
| --- | --- |
| Transport | Dropbox desktop app syncing a shared folder |
| Dropbox API | Not used in this version |
| Script trigger | Manual double-click after Backup / before Restore |
| Background watchers / Task Scheduler | Not used |
| Backup filenames | Preserved exactly as Tally creates them. Tally.ERP 9 Release 6.0+ creates one file per backup, e.g. `TBK900_10000.001`; pre-6.0 creates `TBK900.001`. Multiple companies go into that single file. |
| History | Every upload gets its own timestamped folder; uploads never overwrite |
| Restore target | A fixed local folder that Tally's restore location points to |
| Live usage | Only one PC is the active Tally entry machine at a time |

## 3. Assumptions to Confirm

- [ ] Dropbox desktop app is installed, signed into the same Dropbox account, and fully synced on both `Bestin` and `John`.
- [ ] The shared Dropbox folder path is known on each PC, e.g. `C:\Users\<user>\Dropbox\TallySync`.
- [ ] Tally's backup destination and restore source can each be configured once to a fixed local folder on each PC.
- [ ] Tally backup creates its backup file (`TBK900_10000.001` on Release 6.0+, or `TBK900.001` on older versions) in the local backup folder. Confirm the exact filename on the actual PC (see Open Question 5).
- [ ] Both PCs run Windows 10/11 with Windows PowerShell 5.1 available.
- [ ] The person clicking the scripts is signed into the Windows account where Dropbox is running.
- [ ] Scripts and logs live in a local folder, e.g. `C:\TallySync\`, not inside Dropbox.
- [ ] Backups remain in Dropbox history indefinitely in v1; no automatic deleting of archive sets.

## 4. Folder Layout

### On each PC (`Bestin` and `John`)

```text
C:\TallySync\
  Upload-Backup.cmd          <- click after Tally Backup
  Download-Backup.cmd        <- click before Tally Restore
  TallySync.ps1              <- shared implementation
  tally-sync.config.json     <- machine-specific config (bestin or john)
  outbox\                    <- configured Tally backup destination
  restore\                   <- configured Tally restore source (Tally backup file)
  state\state.json           <- last uploaded/downloaded set
  logs\sync.log              <- append-only activity log
  work\                      <- temporary copy/verify staging
```

Optional: desktop shortcuts named **Upload Backup** and **Download Backup**.

### In Dropbox

```text
Dropbox\TallySync\
  archive\
    2026-12-23_153045_bestin\
      TBK900_10000.001
      manifest.json
    2026-12-23_181522_john\
      TBK900_10000.001
      manifest.json
```

Archive folder names include local timestamp and PC name for clarity. Sorting/choosing the newest set always uses `manifest.json` (`createdUtc`), not folder-name text.

## 5. Repo Layout (Proposed)

```text
PLAN.md
scripts\
  TallySync.ps1
  Upload-Backup.cmd
  Download-Backup.cmd
config\
  bestin.json
  john.json
README.md                 <- one-time setup and user instructions
```

The `.cmd` files call PowerShell with execution policy bypassed for that process only, then pause so messages remain visible.

## 6. Machine Config

Example for `Bestin`:

```json
{
  "machineName": "bestin",
  "displayName": "Bestin",
  "dropboxArchiveDir": "C:\\Users\\besti\\Dropbox\\TallySync\\archive",
  "backupOutboxDir": "C:\\TallySync\\outbox",
  "restoreDir": "C:\\TallySync\\restore",
  "stateDir": "C:\\TallySync\\state",
  "logDir": "C:\\TallySync\\logs",
  "workDir": "C:\\TallySync\\work"
}
```

`John` gets the same structure with `"machineName": "john"` and John's Dropbox path.

During one-time setup, copy `config\bestin.json` or `config\john.json` to `C:\TallySync\tally-sync.config.json` on the matching PC.

## 7. Backup Set Format

### Files

The upload preserves the Tally-generated backup filenames in the set folder.

### `manifest.json`

Written last during upload:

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

Rules:

- `setId` is unique and immutable once finalized.
- `basedOnSetId` records the last backup set known to this PC, for traceability.
- `files` lists every backup file in the set.
- Download validates presence, size, and SHA-256 of every listed file before using the set.

## 8. Upload Flow (clicked after Tally Backup)

1. **Lock:** prevent two script runs on the same PC overlapping.
2. **Read config/state:** confirm `bestin` or `john` and required folders exist.
3. **Find backups:** look for Tally backup files in `outbox` using a pattern (e.g. `TBK900*.0*`) rather than one hard-coded name, so both `TBK900.001` and `TBK900_10000.001` (and any `.002` if Tally increments) are picked up.
   - If none: show “No Tally backup found. Run Tally Backup first.”
4. **Check files are complete/readable:** retry briefly if still locked; if unreadable, show “Backup is still being written or is open. Close Tally and try again.” Do not remove or alter files.
5. **Stale-upload guard:** inspect the newest archive set in Dropbox.
   - If the newest set came from the *other* PC and is newer than what this PC last downloaded/uploaded, and its content differs from this PC's baseline, **refuse** with:
     - “John has a newer backup. On this PC, click Download and restore it in Tally before uploading again.”
   - If no Dropbox sets exist yet, or this PC is already up to date with the newest set, allow.
   - This prevents an idle/outdated PC from overwriting newer work as the "latest" backup.
   - Limitation: this is a workflow guard, not a data merge. It cannot prove the user restored after clicking Download; it only detects when another PC is ahead.
6. **Create staging copy:** copy all outbox backup files to a local `work` staging folder and compute size + SHA-256.
7. **Write manifest:** after all files are copied and hashed, write `manifest.json`.
8. **Move into Dropbox archive:** move the complete staging folder into `archive\<setId>` (unique name; never overwrite).
9. **Verify destination:** confirm files and manifest exist in the archive folder and match the hashes.
10. **Commit locally:** update `state\state.json` with the uploaded set ID and content fingerprint; remove/count the backed-up files from `outbox` so only the next backup appears there.
11. **Report:** show success with set ID and machine name, e.g. “Uploaded backup from Bestin: 2026-12-23_153045_bestin. Dropbox is syncing to John.”
12. **Failure behaviour:** on any failure before step 9, leave `outbox` untouched and show a clear error. Log the failure.

## 9. Download Flow (clicked before Tally Restore)

1. **Lock:** prevent overlapping script runs on the same PC.
2. **Read config/state:** confirm machine and folders exist.
3. **Find newest set:** scan `archive` folders containing `manifest.json`; choose the set with the newest valid `createdUtc` (tie-break by `setId`).
   - If none: show “No backup found in Dropbox yet.”
4. **Validate newest set first:** check every file listed in its manifest exists, has the right size, and matches SHA-256.
   - If the newest set is incomplete or mismatched (for example, Dropbox is still syncing), **abort without falling back to an older backup** and tell the user:
     - “The newest backup from John is still syncing or incomplete. Wait for Dropbox to finish, then click Download again.”
5. **Check Tally is not holding restore files:** if existing `restore` files are locked, abort with “Close Tally, then click Download again.”
6. **Stage:** copy verified files into `work\restore.new` preserving their exact original Tally filenames (e.g. `TBK900_10000.001`). Do not rename; Tally's Restore screen reads backups from the source folder by its own naming convention.
7. **Swap:** replace the contents of `restore` with the verified staged set. Avoid leaving a half-replaced folder; use rename if possible, otherwise clear-and-copy with rollback on error.
8. **Update state:** record `lastDownloadedSetId`, source machine (`bestin`/`john`), set timestamp, and content fingerprint.
9. **Report:** show “Downloaded backup from John created 23 Dec 2026 6:15 PM. Open Tally Restore and restore the company now.” Include the set ID.
10. **Failure behaviour:** if validation or swap fails, keep the previous `restore` contents intact where possible and log the error.

## 10. Multi-Company Backup Sets

**Researched and confirmed (official Tally.ERP 9 documentation):** selecting multiple companies does **not** create multiple files. Tally writes the backup of all selected companies into **one** file.

- Tally.ERP 9 Release 6.0+ stores it as `TBK900_10000.001` (the 5-digit part can vary, e.g. `TBK900_04557.001` is shown in the docs). Versions before Release 6.0 used `TBK900.001`.
- Official Release 5.5 Restore docs state directly: "The backup of the companies is stored in a single file, named TBK900.001".
- The Restore screen lists all companies found inside that one backup file, and lets you restore some or all of them.
- Therefore the earlier plan assumption of `TBK900.001`, `TBK900.002`, ... per company was **wrong** and has been removed.

Practical consequences for the scripts:

- Upload should still accept all matching backup files in `outbox` into one set, in case Tally ever produces an extra file, but normally a set contains one `.001` file.
- Download preserves the exact filename; Tally's own Restore screen handles company selection from that single file.
- The user should run one Backup action (selecting all needed companies), then one Upload.
- What is **not** documented: whether a second backup into a non-empty folder overwrites the file or increments the extension to `.002`. The script's wildcard lookup and "clean outbox after upload" behaviour cover either case; confirm with a quick test (Test Plan item 3).

## 11. Switching PC Workflow (User Instructions)

**From Bestin to John:**

1. On Bestin: Tally Backup → select company → Backup.
2. On Bestin: click **Upload**.
3. Wait for Dropbox to finish syncing.
4. On John: click **Download**.
5. On John: Tally Restore → select company → Restore.
6. John is now the active machine.

**From John to Bestin:** same steps with the names reversed.

**Rules to display in README / shortcut reminder:**

- Do not enter data on both PCs at the same time.
- When Upload says the other PC has a newer backup, do not bypass it; Download and Restore first.
- Always Upload after Backup and Download before Restore on the machine being switched to.

## 12. Error Messages (User-Friendly)

| Situation | Message shown |
| --- | --- |
| No files in outbox | “No Tally backup found. Run Tally Backup first, then click Upload again.” |
| Backup file locked/incomplete | “The backup file is still being written or open. Close Tally and try Upload again.” |
| Dropbox archive folder missing/offline | “Dropbox folder not found. Make sure Dropbox is running and the TallySync folder is available offline.” |
| Other PC has newer backup | “John has a newer backup. Click Download, restore it in Tally, then upload again.” |
| Newest Dropbox set incomplete | “The newest backup from John is still syncing. Wait for Dropbox to finish, then click Download again.” |
| No Dropbox backups | “No backup found in Dropbox yet. Upload a backup from one of the PCs first.” |
| Tally holds restore files | “Close Tally, then click Download again.” |
| Unexpected copy/verify failure | “Backup transfer failed. Your existing files were kept. See C:\TallySync\logs\sync.log.” |

## 13. One-Time Setup (Performed by Installer, Not Daily User)

1. Install/sign into Dropbox desktop app on Bestin and John; ensure `TallySync` is available offline on both.
2. Copy the scripts/config to `C:\TallySync\` on each PC with the correct machine config.
3. Create `C:\TallySync\outbox`, `restore`, `state`, `logs`, `work`.
4. In Tally on Bestin and John:
   - Set backup destination/default to `C:\TallySync\outbox`.
   - Set restore location/default to `C:\TallySync\restore`.
5. Add desktop shortcuts to `Upload-Backup.cmd` and `Download-Backup.cmd`.
6. Perform the test plan below before real use.

## 14. Test Plan

1. **Single upload/download:** Backup on Bestin → Upload → Download on John → Restore → verify company opens and voucher count/date matches.
2. **Reverse direction:** Backup on John → Upload → Download on Bestin → Restore → verify data.
3. **Multi-company:** select two companies in one backup → verify Tally produces one file (note its exact name), then Upload/Download and confirm both companies appear in Tally's Restore list and restore correctly.
4. **Stale guard:** after John uploads newer data, try Upload from Bestin with old local data → verify refusal message, then Download + Restore + Backup + Upload works.
5. **Offline/incomplete Dropbox:** pause Dropbox or test before sync completes → verify Upload does not delete outbox and Download refuses incomplete newest set.
6. **Locked file:** leave Tally restore open/file locked → verify Download aborts without corrupting `restore`.
7. **Duplicate content:** both PCs upload identical content → verify no data loss and next legitimate upload is not permanently blocked.
8. **Restart/resume:** confirm state/log files survive reboot and scripts show which PC (`Bestin`/`John`) is active.
9. **Clean output folder / repeated backup:** after successful upload, confirm `outbox` is empty and check what filename Tally creates on the next backup. Also test taking two backups without uploading in between to see whether Tally overwrites `.001` or creates `.002`; record the result in Open Question 5.

## 15. Out of Scope for v1

- Automatic merging of changes made on both PCs.
- Automatic scheduled backups or background sync.
- Dropbox API integration (no tokens/keys).
- Encryption, password management, or restoring password-protected Tally backups.
- Automatic pruning of Dropbox archive history.
- Auto-restore into Tally (user always uses Tally's Restore screen).

## 16. Open Questions for Review

1. Confirm exact Dropbox folder path on Bestin and John, or should config use a default under each user's profile?
2. Confirm Tally version and that backup destination and restore source are separately configurable once.
3. Should archive history stay unlimited in Dropbox, or add a retention option later (e.g. keep last N sets / N days)?
4. Should the success/error UI be a console window or a simple popup dialog?
5. During the first test on the actual PC, record the exact backup filename Tally generates (expected `TBK900_10000.001` on Release 6.0+, `TBK900.001` on pre-6.0) and whether a second backup into the same folder creates `.002` or overwrites. The script uses the wildcard `TBK900*.0*` so either is handled, but confirm the pattern covers the real filename. Also confirm whether restoring a Release 6.x `TBK900_xxxxx.001` file works directly from the source folder without renaming.
