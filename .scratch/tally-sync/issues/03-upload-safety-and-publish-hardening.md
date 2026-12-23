# 03: Upload refusal, retry, and publish hardening

**What to build:** Upload behaves safely and predictably when the PC is not ready, the backup is still being written, or Dropbox/archive conditions go wrong. The operator gets plain-language refusals without losing backup files, repeated uploads never collide or overwrite history, and a successful publish is never invalidated by cleanup problems.

**Blocked by:** 01 Upload a Tally backup into the Dropbox archive

**Status:** ready-for-agent

- [ ] Upload shows the exact "No Tally backup found..." message, exits non-zero, changes nothing, and logs the refusal when no matching backup exists in the outbox.
- [ ] Upload shows the exact missing-outbox-folder message when the configured outbox does not exist, and the exact Dropbox-folder-not-found message when the archive path is missing or offline; both exit non-zero, change nothing, and log the outcome.
- [ ] Upload checks every candidate backup file is readable and not locked with a short bounded retry; if still locked or unreadable, it aborts with the exact "still being written or open" message, leaves the outbox untouched, and logs the failure.
- [ ] Upload detects when a source backup file changes size or timestamp while being copied and treats it as still being written, aborting with the same locked/incomplete message while leaving the outbox untouched.
- [ ] When two uploads would receive the same timestamped set ID, Upload publishes the second under a unique numeric-suffixed `setId` (`_2`, `_3`, ...) that matches the manifest and folder name; no existing archive set is ever overwritten.
- [ ] Archive publication is atomic from the archive's perspective: staging happens outside `archive`, and cross-volume publishing copies to a temporary sibling on the destination volume before renaming into `archive`, so a partially published set never appears as a discoverable archive folder.
- [ ] If destination verification fails after publication, Upload removes only the newly published set, leaves the outbox untouched, exits non-zero with the generic failure message, and logs the technical failure.
- [ ] If removing uploaded files from the outbox fails after verified publication, the published set and state update remain committed, the operator sees the upload-succeeded-but-cleanup-failed warning, the failure is logged, and only the files included in that set are targeted for removal.
- [ ] The entrypoint-level test harness covers empty outbox, missing outbox, missing archive folder, locked outbox file, source-change-during-copy, same-second set ID collision, failed destination verification, and outbox cleanup failure using filesystem fixtures and exclusive handles.
