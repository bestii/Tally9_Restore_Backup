# 01: Upload a Tally backup into the Dropbox archive

**What to build:** The installer can configure a PC with its machine identity and runtime folders, and the operator can run a double-click Upload command after Tally Backup. Upload finds all matching Tally backup files in the outbox, stages and hashes them, writes a manifest last, publishes a new immutable timestamped set into the shared Dropbox archive, verifies it, clears only the uploaded files from the outbox, updates local state, logs the run, and reports the set ID. This first slice also establishes the standalone entrypoint-level test harness used by later tickets.

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

- [ ] The shared PowerShell entry point accepts the `Upload` operation and an optional config-file path, uses the machine config by default, returns exit code 0 on success and non-zero on failure, and never pauses for input.
- [ ] An Upload launcher invokes the shared entry point with execution policy bypassed for that process only and pauses at the end so the operator can read the result; ready-made Bestin and John config templates contain all required fields.
- [ ] Machine config loads and validates `machineName`, `displayName`, Dropbox archive path, outbox, restore, state, log, and work paths; machine identity comes only from config. Missing or invalid config shows the not-set-up message, exits non-zero, and changes nothing.
- [ ] Upload finds every regular file matching `TBK900*.0*` case-insensitively in the outbox, includes all matches in one set (including `TBK900.001`, `TBK900_10000.001`, and `.002`), and ignores unrelated files.
- [ ] Upload copies candidates into local work staging, computes byte size and lowercase hex SHA-256, and writes a schema-version-1 manifest containing `setId`, `machineName`, `createdUtc` in UTC ISO-8601 with `Z`, `basedOnSetId`, and a deterministically sorted `files` list with exact names, sizes, and hashes; the manifest is written last in staging.
- [ ] Upload publishes the set as an archive folder named exactly by its unique timestamped `setId`, never overwrites an existing set, verifies every published file and the manifest against the recorded sizes and hashes, deletes only the uploaded files from the outbox, updates local state's `lastUploadedSetId` and baseline, and reports success with display name and set ID.
- [ ] Every run appends a local log entry with timestamp, machine name, operation, outcome, set ID when known, and messages; a failure before verified publish leaves the outbox untouched, cleans up the run's staging best-effort, and exits non-zero with the generic failure message pointing to the log.
- [ ] A standalone Windows PowerShell 5.1 test harness with no external modules or Pester dependency creates temp workspaces and a fake Dropbox archive, invokes the entry point as a child process with a temp config, and asserts exit code, user-facing output, archive folder and manifest contents, outbox cleanup, state, and log for single-file, multi-file, and pre-6.0/6.0+ filename uploads.
