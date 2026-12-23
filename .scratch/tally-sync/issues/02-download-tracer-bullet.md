# 02: Download the newest archive set into the restore folder

**What to build:** The operator on the receiving PC can run a double-click Download command before Tally Restore. Download finds the newest published set in the Dropbox archive by manifest `createdUtc`, verifies its listed files, stages them with their exact original Tally filenames, swaps the verified set into the configured restore folder, updates local state, logs the run, and tells the operator which PC and time the backup came from plus the set ID to restore in Tally.

**Blocked by:** 01 Upload a Tally backup into the Dropbox archive

**Status:** ready-for-agent

- [ ] The shared PowerShell entry point accepts the `Download` operation with the same optional config path, returns exit code 0 on success and non-zero on failure, and never pauses; a Download launcher invokes it with execution policy bypassed and pauses so the operator can read the message.
- [ ] Download scans immediate archive subfolders, ignores folders without a manifest, and selects the published set with the newest manifest `createdUtc`, breaking ties by `setId` ordinal rather than sorting folder names.
- [ ] Download verifies every file listed in the selected manifest exists with the exact listed size and SHA-256 before using the set, and copies only listed files while preserving their exact Tally filenames unchanged (including multi-file sets and combined multi-company backup files).
- [ ] Download stages verified files in a clean local work area, places the set into the configured restore folder without mixing old and new backup files, and leaves the Dropbox archive untouched.
- [ ] A successful Download updates local state's `lastDownloadedSetId` and baseline (set ID, source machine, `createdUtc`, content fingerprint) and reports the source PC by display name, the creation time formatted in local time (e.g. "23 Dec 2026 6:15 PM"), the set ID, and instruction to open Tally Restore.
- [ ] Every run appends a local log entry with timestamp, machine name, operation, outcome, set ID when known, and messages; the shared entrypoint-level test harness asserts the full upload→download round trip in both directions (Bestin→John and John→Bestin), newest-set selection by `createdUtc` and tie-break, multi-file exact-name preservation, archive non-modification, and state/log persistence across separate process invocations.
