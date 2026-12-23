# Tally Backup Sync — Operator Runbook (Bestin ↔ John)

This tool moves a normal Tally.ERP 9 backup from one PC to the other through a
shared Dropbox folder. It uses two double-click launchers on each PC:

- **Upload Backup** — run right after Tally Backup on the PC that is currently
  being used for entry.
- **Download Backup** — run on the other PC right before Tally Restore.

The scripts use only the local Dropbox desktop folder and normal Tally Backup /
Restore screens. There is **no** Dropbox API, OAuth, token, network call,
background watcher, scheduled task, tray app, or automatic restore.

---

## Workflow Rules — Read First

1. **Only one PC is the active Tally entry machine at a time.**
   Do not enter data on both Bestin and John at the same time.
2. **Never bypass the stale-upload refusal.**
   If Upload says **"<OtherPC> has a newer backup. Click Download, restore it in
   Tally, then upload again."**, stop. On this PC click **Download Backup**,
   restore that backup in Tally, and only then run Tally Backup and Upload
   again. Do not rename, delete, or work around files in Dropbox to avoid this
   message.
3. **Always Upload after Backup and Download before Restore.**
   Backup → Upload on the current PC, then Download → Restore on the other PC.
4. **The stale-upload guard is a workflow check only.**
   It detects that the other PC has a newer backup with different content than
   this PC's saved baseline. It cannot prove that a Tally restore actually
   happened, and it does **not** merge data from the two PCs. The scripts never
   read, parse, or change Tally company data.

---

## Repo Layout

```text
README.md                         this runbook
scripts\
  TallySync.ps1                   shared implementation (PowerShell 5.1)
  Upload-Backup.cmd               Upload launcher (pauses at the end)
  Download-Backup.cmd             Download launcher (pauses at the end)
config\
  bestin.json                     Bestin machine config template
  john.json                       John machine config template
tests\
  Test-TallySync.ps1              standalone automated test harness
```

Scripts, config, logs, state, and temporary work files live in `C:\TallySync\`
on each PC and stay **outside** Dropbox. Only backup sets are shared.

---

## One-Time Setup Checklist (Run on Each PC: Bestin and John)

Do every item below on **both** Bestin and John before real use.

### 1. Dropbox

- [ ] Install the Dropbox desktop app on Bestin and John.
- [ ] Sign both PCs into **the same Dropbox account**.
- [ ] Make the shared `TallySync` folder available offline on both PCs.
- [ ] Confirm the shared Dropbox layout has an `archive` folder:

```text
Dropbox\TallySync\
  archive\
    <setId>\
      TBK900_10000.001        Tally-generated backup filename(s), unchanged
      manifest.json
```

`Dropbox\TallySync\archive\` is the shared archive. The exact path on each PC
depends on the Windows user and Dropbox location; you will enter the real
local path in `dropboxArchiveDir` in the next steps. The archive folder must
already exist.

### 2. Copy the scripts

- [ ] Create `C:\TallySync\` on each PC (local disk, not inside Dropbox).
- [ ] Copy these three files from the repo's `scripts\` folder into
      `C:\TallySync\`:
  - `TallySync.ps1`
  - `Upload-Backup.cmd`
  - `Download-Backup.cmd`

### 3. Install the correct machine config

- [ ] Copy the matching template to `C:\TallySync\tally-sync.config.json`:
  - On **Bestin**: copy `config\bestin.json` →
    `C:\TallySync\tally-sync.config.json`
  - On **John**: copy `config\john.json` →
    `C:\TallySync\tally-sync.config.json`
- [ ] Edit `C:\TallySync\tally-sync.config.json` and set `dropboxArchiveDir`
      to that PC's actual local path to the shared `archive` folder (for
      example `C:\Users\<user>\Dropbox\TallySync\archive`). Also update any
      other machine-specific paths if needed.

Config fields (all eight are required, all must be non-empty strings; paths
must be absolute):

| Field | Meaning |
| --- | --- |
| `machineName` | Stable lowercase identifier: `bestin` or `john` |
| `displayName` | Name shown in messages: `Bestin` or `John` |
| `dropboxArchiveDir` | Local path to the shared `Dropbox\TallySync\archive` folder (must exist) |
| `backupOutboxDir` | Tally backup destination: `C:\TallySync\outbox` |
| `restoreDir` | Tally restore source: `C:\TallySync\restore` |
| `stateDir` | `C:\TallySync\state` |
| `logDir` | `C:\TallySync\logs` |
| `workDir` | `C:\TallySync\work` |

The templates already use `C:\TallySync\...` for the local folders and show
example Dropbox paths (`C:\Users\besti\Dropbox\TallySync\archive` for Bestin
and `C:\Users\john\Dropbox\TallySync\archive` for John). **Edit the Dropbox
path** to match that PC. If the config is missing or invalid, the script shows
`Tally Sync is not set up correctly. Check C:\TallySync\tally-sync.config.json.`

Do not edit the scripts to change machine settings; use the config file.

### 4. Create the runtime folders

- [ ] On each PC create these folders:

```text
C:\TallySync\outbox\
C:\TallySync\restore\
C:\TallySync\state\
C:\TallySync\logs\
C:\TallySync\work\
```

Notes on shipped behavior:

- `outbox` must exist for Upload. If it is missing, Upload refuses with
  `Backup folder not found at <path>. Check Tally's backup destination and try again.`
- `restore` is created on demand by Download if it is absent or empty.
- `state`, `logs`, and `work` are also created on demand when needed.
- The shared Dropbox `archive` folder must exist; it is **not** created by the
  scripts. If it is missing or unavailable, both operations show the
  Dropbox-folder message and do nothing.

### 5. Add desktop shortcuts

- [ ] On each PC, create a desktop shortcut named **Upload Backup** pointing to
      `C:\TallySync\Upload-Backup.cmd`.
- [ ] Create a desktop shortcut named **Download Backup** pointing to
      `C:\TallySync\Download-Backup.cmd`.

The launchers pause at the end (`Press any key to continue . . .`) so the
message stays visible. The underlying script never pauses.

### 6. Configure Tally

- [ ] In Tally on each PC, set the backup destination to `C:\TallySync\outbox`.
- [ ] In Tally on each PC, set the restore source/location to
      `C:\TallySync\restore`.

### 7. Prove the setup before real use

- [ ] Run the **nine-scenario Manual Test Plan** below on the real Bestin and
      John PCs and record the on-site answers before daily use.

---

## Daily Switching Steps

**Remember:** Upload after Backup, Download before Restore. Only one PC is the
active entry machine at a time.

### Bestin → John (John becomes the active machine)

1. **On Bestin:** open Tally, run **Tally Backup**, and select the
   company/companies to back up. Tally writes the backup into
   `C:\TallySync\outbox`.
2. **On Bestin:** double-click **Upload Backup**.
   - Expected success message (exit code 0):
     `Uploaded backup from Bestin: <setId>. Dropbox is syncing to the other PC.`
   - The uploaded files are removed from Bestin's outbox after the archive copy
     is verified.
3. **Wait for Dropbox to finish syncing** on Bestin and John. The new set
   folder appears under `Dropbox\TallySync\archive\<setId>\`.
4. **On John:** double-click **Download Backup**.
   - Expected success message (exit code 0):
     `Downloaded backup from Bestin: <setId>, created <date and time>. Open Tally Restore.`
   - Example date/time format: `23 Dec 2026 6:15 PM` (local time).
   - Files land in `C:\TallySync\restore` with their exact original Tally
     filenames.
5. **On John:** open Tally, run **Tally Restore**, select the company/companies
   from the backup, and restore.
6. **John is now the active Tally entry machine.** Bestin should not be used
   for entry until work is transferred back.

### John → Bestin (Bestin becomes the active machine)

1. **On John:** Tally Backup → select the company/companies.
2. **On John:** click **Upload Backup**. Expect:
   `Uploaded backup from John: <setId>. Dropbox is syncing to the other PC.`
3. **Wait for Dropbox to finish syncing** on both PCs.
4. **On Bestin:** click **Download Backup**. Expect:
   `Downloaded backup from John: <setId>, created <date and time>. Open Tally Restore.`
5. **On Bestin:** Tally Restore → select the company/companies → restore.
6. **Bestin is now the active Tally entry machine.**

### What success and refusal look like

- **Success:** script exit code `0`; one success message on the console;
  launcher stays open until a key is pressed.
- **Refusal or failure:** non-zero exit code (currently `1`); one plain-language
  message on the console; launcher pauses. Existing outbox or restore files
  are left intact wherever possible, so you can fix the cause and retry.
- Programmatic form (the launchers pass the same arguments):

```text
powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\TallySync\TallySync.ps1 -Operation Upload
powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\TallySync\TallySync.ps1 -Operation Download
```

Without `-ConfigPath`, the script uses `C:\TallySync\tally-sync.config.json`.

---

## Console Messages Reference

All normal user-facing output is one final message. Exact shipped messages:

| Situation | Message shown | Exit code | What to do |
| --- | --- | --- | --- |
| Upload succeeded | `Uploaded backup from <DisplayName>: <setId>. Dropbox is syncing to the other PC.` | 0 | Wait for Dropbox to sync, then Download on the other PC. |
| Download succeeded | `Downloaded backup from <DisplayName>: <setId>, created <local date/time>. Open Tally Restore.` | 0 | Open Tally Restore and restore the company/companies. |
| No backup files in outbox | `No Tally backup found. Run Tally Backup first, then click Upload again.` | 1 | Run Tally Backup into `C:\TallySync\outbox`, then click Upload Backup again. Only files matching `TBK900*.0*` are uploaded. |
| Backup file locked/incomplete | `The backup file is still being written or open. Close Tally and try Upload again.` | 1 | Wait for Tally to finish writing, close Tally if needed, then click Upload Backup again. Outbox is untouched. |
| Dropbox archive folder missing/offline | `Dropbox folder not found. Make sure Dropbox is running and the TallySync folder is available offline.` | 1 | Start Dropbox, make sure `TallySync` is available offline, and check `dropboxArchiveDir` in `C:\TallySync\tally-sync.config.json`. Nothing was moved. |
| Other PC has a newer backup (stale-upload guard) | `<OtherPC> has a newer backup. Click Download, restore it in Tally, then upload again.` | 1 | **Mandatory stop.** On this PC click Download Backup, restore in Tally, then run Tally Backup and Upload again. Do not bypass. Outbox is untouched. |
| Newest Dropbox set incomplete, mismatched, or unreadable | `The newest backup from <OtherPC> is still syncing. Wait for Dropbox to finish, then click Download again.` | 1 | Wait for Dropbox to finish syncing, then click Download Backup again. The script never falls back to an older set; existing restore files are untouched. |
| Newest Dropbox manifest unreadable/unusable and source PC unknown | `The newest backup is still syncing. Wait for Dropbox to finish, then click Download again.` | 1 | Same as above. If it persists after Dropbox is fully synced, check the log and the archive folder; do not restore an older set manually. |
| No Dropbox backups yet | `No backup found in Dropbox yet. Upload a backup from one of the PCs first.` | 1 | Run Tally Backup and Upload Backup on the active PC first. |
| Tally holds restore files | `Close Tally, then click Download again.` | 1 | Close Tally (or any program locking a file in `C:\TallySync\restore`), then click Download Backup again. Restore folder is untouched. |
| Another run is already active on this PC | `Tally Sync is already running on this PC. Wait for it to finish, then try again.` | 1 | Wait for the other Upload/Download window to finish. The lock is released automatically when a run ends or crashes. |
| Missing outbox folder | `Backup folder not found at <path>. Check Tally's backup destination and try again.` | 1 | Create `C:\TallySync\outbox`, confirm Tally's backup destination points to it, and check `backupOutboxDir` in the config. |
| Invalid or missing config | `Tally Sync is not set up correctly. Check C:\TallySync\tally-sync.config.json.` | 1 | Fix the config (all eight fields required, absolute paths, lowercase `machineName`) or restore the correct Bestin/John template. |
| Unexpected copy/verify/swap/state failure | `Backup transfer failed. Your existing files were kept. See C:\TallySync\logs\sync.log.` | 1 | Open `C:\TallySync\logs\sync.log` and check the latest entry's `detail` field. Existing outbox/restore files were kept; retry after fixing the cause. |
| Upload succeeded but outbox cleanup failed | `Backup uploaded, but old files could not be removed from the outbox. Check C:\TallySync\outbox before the next Tally Backup. See C:\TallySync\logs\sync.log.` | 1 | The archive set and local state were updated, but old backup file(s) remain in the outbox. Check/remove the uploaded backup files before the next Tally Backup so they are not uploaded again. |

---

## Important Behavior and Limits

- **Local log:** every run except an invalid/missing config appends one entry to
  `C:\TallySync\logs\sync.log` (or the configured `logDir`). Each line has a UTC
  timestamp, `machine`, `operation`, `outcome` (`success`, `refusal`, or
  `failure`), `setId`, the user-facing `message`, and technical `detail` on
  failure/refusal. The log is append-only in v1: no automatic rotation or
  pruning. Logs are never stored in Dropbox.
- **State file:** `C:\TallySync\state\state.json` records `lastUploadedSetId`,
  `lastDownloadedSetId`, and the `baseline` (set ID, source machine, `createdUtc`,
  and content fingerprint) used by the stale-upload guard. It is updated only
  after a verified upload or a successful restore-folder swap and persists
  across restarts.
- **Run lock:** Upload and Download share a local per-PC lock file at
  `C:\TallySync\state\run.lock`. The empty lock file stays in the local state
  folder; Windows releases the exclusive handle automatically if the process
  exits, crashes, or the window is closed. It is not shared through Dropbox.
- **Archive history:** every upload creates a new immutable set folder
  `archive\<setId>\` (where `setId` is a local timestamp plus machine name,
  with `_2`, `_3`, ... added if needed). History is unlimited in v1; no set is
  overwritten, modified, or automatically deleted. Do not delete archive sets
  unless you intentionally want to remove history.
- **Opaque Tally files:** backups are preserved byte-for-byte with their exact
  original Tally filenames. The scripts never rename, parse, merge, or rewrite
  Tally files. Upload matches the wildcard `TBK900*.0*` (case-insensitive), so
  `TBK900.001`, `TBK900_10000.001`, and possible `.002` files are all handled.
  Unrelated files in the outbox are left alone and not included in the set.
- **Multi-company backup is one file:** selecting multiple companies in Tally
  produces one combined backup file, not one file per company. Run one Tally
  Backup selecting all needed companies, then one Upload; after Download,
  Tally's Restore screen lists the companies inside that single file.
- **Download selection and safety:** Download picks the newest published set
  by `manifest.json`'s `createdUtc` (tie-break by set ID), not by folder name.
  Archive folders without `manifest.json` are treated as unpublished and
  ignored. For the chosen set, every listed file's presence, size, and SHA-256
  are verified; if anything is missing, mismatched, or the manifest is invalid,
  Download refuses without falling back to an older set. It stages and swaps
  the whole restore folder and rolls back on swap failure. The Dropbox archive
  is never modified by Download.
- **No background behavior:** no automatic merging, encryption, Tally parsing,
  auto-delete of history, detection of whether Tally is running, or automatic
  restore. The operator always uses Tally's Backup and Restore screens.

---

## Manual Test Plan (Nine Scenarios)

Run these on the real Bestin and John PCs with real Tally and Dropbox **before
real use**. Use sample/test companies where possible. For each scenario, check
both the console message and exit behavior (window pauses on every run).

### 1. Single upload/download — Bestin → John

- On Bestin: Tally Backup → select company → Backup.
- Click **Upload Backup** on Bestin; expect the success message with a set ID
  and exit 0.
- Wait for Dropbox to finish syncing.
- On John: click **Download Backup**; expect the success message naming
  **Bestin**, the set ID, and a local creation date/time.
- On John: Tally Restore → select the company → restore. Verify the company
  opens and voucher count/date matches Bestin.

### 2. Single upload/download — John → Bestin

- Repeat scenario 1 in reverse: John Backup → Upload Backup → wait for Dropbox
  → Bestin Download Backup → Bestin Tally Restore. Verify the data matches.

### 3. Multi-company backup

- In one Tally Backup on the current PC, select **two companies** and back up.
- Confirm Tally produces **one** backup file and record its exact filename in
  the On-Site Verification Record below.
- Upload on that PC, wait for Dropbox, Download on the other PC.
- In Tally Restore on the receiving PC, confirm both companies are listed from
  that single backup file and restore correctly.

### 4. Stale-upload guard

- After John has uploaded newer data, leave Bestin with older local data.
- On Bestin: create/attempt a local backup and click **Upload Backup**.
- Verify Bestin refuses with
  **"John has a newer backup. Click Download, restore it in Tally, then upload again."**
  (exit 1), and Bestin's outbox files remain untouched.
- On Bestin: Download Backup → Tally Restore → then run Tally Backup →
  Upload Backup. Verify the recovery upload succeeds. Do not bypass the refusal.

### 5. Offline / incomplete Dropbox

- **Missing archive folder:** with Dropbox not running or the archive path
  unavailable, click Upload and Download. Verify both show
  **"Dropbox folder not found. Make sure Dropbox is running and the TallySync folder is available offline."**
  (exit 1) and leave outbox/restore untouched. (The scripts make no network
  calls; if the local archive folder exists and is writable, Upload writes to
  it and Dropbox syncs later.)
- **Incomplete sync:** on the receiving PC, click Download Backup before
  Dropbox has finished bringing down the newest set. Verify it shows
  **"The newest backup from <OtherPC> is still syncing. Wait for Dropbox to finish, then click Download again."**
  (exit 1), does not fall back to an older backup, and leaves the existing
  `restore` folder untouched. Wait for sync, click Download again, and verify
  success.

### 6. Locked file

- **Backup file locked:** open/lock a backup file in `C:\TallySync\outbox` (or
  click Upload while Tally is still writing it). Verify Upload shows
  **"The backup file is still being written or open. Close Tally and try Upload again."**
  (exit 1), creates no archive set, and leaves outbox files untouched. Close
  the file/lock and retry successfully.
- **Restore file locked:** leave a file in `C:\TallySync\restore` open/locked
  (or Tally holding it) and click Download. Verify it shows
  **"Close Tally, then click Download again."** (exit 1) and leaves the existing
  restore folder intact. Close the lock/Tally and retry successfully.

### 7. Duplicate content

- Put the same backup content (same filename and bytes) in both PCs' outbox
  (or upload the same content from both PCs).
- Upload from one PC, then from the other. Verify both uploads are accepted
  (the second is not refused as stale because content matches the baseline),
  archive history keeps both sets, and no data is lost.
- Then make a new, changed backup after Download + Restore and verify the next
  legitimate Upload is not permanently blocked.

### 8. Restart / state persistence

- Reboot both PCs (or close and reopen everything).
- Confirm `C:\TallySync\state\state.json` and `C:\TallySync\logs\sync.log` still
  exist and retain previous entries, and that machine identity (`Bestin` /
  `John`) still appears correctly in messages and logs.
- Verify the stale-upload guard still respects the saved baseline after the
  restart (for example, an outdated outbox upload is still refused, while a
  Download/Upload flow works normally).

### 9. Clean outbox / repeated backup filename behavior

- After a successful Upload, confirm no `TBK900*.0*` backup files remain in
  `C:\TallySync\outbox` (unrelated files, if any, remain).
- Run Tally Backup again and record the exact filename Tally creates.
- Take **two backups without uploading in between** and record whether Tally
  overwrites `.001` or creates `.002` (see the On-Site Verification Record).
- Click Upload Backup and verify all matching backup files currently in the
  outbox are included in one uploaded set and then cleaned from the outbox.

---

## On-Site Verification Record

Fill this in during the first real-PC test, before daily use.

| Item to record | Bestin | John | Notes |
| --- | --- | --- | --- |
| Tally version / release | | | |
| Actual configured `dropboxArchiveDir` local path | | | |
| Exact Tally backup filename produced (e.g. `TBK900_10000.001` or `TBK900.001`) | | | |
| Second backup into a non-empty outbox: overwrites `.001` or creates `.002`? Record actual filenames | | | |
| Does Tally restore a Release 6.x `TBK900_xxxxx.001` file directly from `C:\TallySync\restore` **without renaming**? (Yes/No; note any issues) | | | |
| Manual test plan completed by / date | | | |

If Tally creates a backup filename that does not match `TBK900*.0*`, or Tally's
Restore screen does not list/restore the downloaded file without renaming, stop
before real use and get help; do not hand-rename files in the archive or
restore folder as a workaround.

---

## Automated Tests

The repo includes a standalone Windows PowerShell 5.1 test harness with no
external modules (no Pester required). From the repo root run:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\Test-TallySync.ps1
```

What it does:

- Creates a fresh temporary workspace per test and cleans it up afterward.
- Writes temporary Bestin and John configs that point every runtime folder
  (`outbox`, `restore`, `state`, `logs`, `work`) into that workspace, with one
  shared temporary folder acting as the Dropbox archive.
- Invokes the real `scripts\TallySync.ps1` entry point in child PowerShell
  processes with `-Operation Upload|Download` and `-ConfigPath ...` — the same
  contract the launchers use.
- Uses filesystem fixtures (backup files, archive sets/manifests, malformed
  manifests, wrong sizes/hashes), exclusive file-handle helpers for lock
  contention, and force-terminated child processes to test lock release.
- Exercises upload/download round trips in both directions, multi-file and
  multi-company-style filename handling, exact filenames preserved, stale
  upload guard allow/refuse cases, baseline persistence across processes,
  duplicate-content behavior, validation failures with no fallback, restore
  lock refusal, restore swap rollback, outbox cleanup behavior, run locking,
  config validation, and all console messages/exit codes on the temp fixtures.

Each test prints `[PASS]` or `[FAIL]`, followed by a summary. The harness exits
`0` only if all tests pass and exits non-zero if any assertion fails.

**What a passing run proves:** the script contract and transfer behavior are
working against the temporary filesystem fixtures — message text, exit codes,
archive/manifest structure, hashing, state, logs, stale guard, rollback, and
locking.

**What it does NOT prove:**

- That real Tally Restore opens and restores a downloaded backup, or that real
  Tally Backup writes the expected file.
- Real Dropbox sync latency, partial-sync timing, or account/folder behavior.
- Actual Tally filename quirks on Bestin and John (exact filename, `.001`
  overwrite vs `.002`, or whether Release 6.x restores `TBK900_xxxxx.001`
  without renaming).
- The `.cmd` launchers and desktop shortcuts on a real Windows desktop (double-
  click smoke check on each real PC).

Those items must be verified with the **Manual Test Plan** above.
