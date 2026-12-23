# 04: Download validation and restore safety

**What to build:** Download never restores a backup that is incomplete, corrupted, unreadable, or blocked by Tally, and never silently falls back to an older backup. The operator receives an exact recovery message, existing restore files remain intact on failure, and the restore folder is replaced only as one complete verified set.

**Blocked by:** 02 Download the newest archive set into the restore folder

**Status:** ready-for-agent

- [ ] Download shows the exact no-backups-in-Dropbox message and exits non-zero when the archive contains no published sets, leaving the restore folder untouched.
- [ ] A published folder whose `manifest.json` exists but cannot be read, parsed, or validated as a supported schema aborts Download with the incomplete/still-syncing message instead of skipping it or falling back to an older set.
- [ ] Download verifies every manifest-listed file exists in the set folder with exact listed size and matching SHA-256 (case-insensitive hash comparison), and validates every file name as a plain filename with no separators or traversal; any mismatch aborts with the incomplete/still-syncing message naming the source PC when known, exits non-zero, and leaves the restore folder untouched.
- [ ] Download never falls back to an older valid set when the newest selected set fails manifest or file validation; the failure is logged.
- [ ] Before modifying `restore`, Download checks existing restore files are not locked; if any is held open exclusively, it aborts with the exact "Close Tally, then click Download again." message, exits non-zero, leaves restore contents untouched, and logs the refusal.
- [ ] Download creates the restore folder on demand when it is absent or empty and completes a normal verified swap (staging cleanly, re-verifying staged files, and removing leftover working state afterward).
- [ ] If swapping the verified staged set into `restore` fails partway, Download restores the previous restore contents, avoids leaving a mixed old/new set, exits non-zero with the generic failure message pointing to the log, and logs the technical failure.
- [ ] The entrypoint-level test harness covers no backups, malformed manifest, unsupported schema, missing file, wrong-size file, wrong-hash file, no-fallback-to-older-set, locked restore file, absent restore folder, and induced swap failure with rollback; assertions cover exit code, message, restore contents, archive non-modification, and log.
