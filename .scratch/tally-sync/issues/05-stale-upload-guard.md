# 05: Stale-upload guard with content baseline

**What to build:** Upload refuses to publish from an outdated PC when the other PC has already produced a newer backup with different content, and tells the operator to Download and restore first. The guard allows normal uploads, allows identical content from both PCs, and persists its baseline across restarts so uploads never overwrite or hide newer work as the "latest" backup.

**Blocked by:** 01 Upload a Tally backup into the Dropbox archive; 02 Download the newest archive set into the restore folder

**Status:** ready-for-agent

- [ ] Manifest content fingerprint is derived from the canonical ordered list of `(name, size, sha256)` entries (files sorted by name) and is identical across machines, set IDs, uploaders, and creation times for identical backup content.
- [ ] Local state records `lastUploadedSetId`, `lastDownloadedSetId`, and a baseline containing `setId`, `machineName`, `createdUtc`, and `contentFingerprint`; any successful upload or download replaces the baseline with that set, and the state persists across separate process runs.
- [ ] Upload inspects the newest readable archive manifest by `(createdUtc, setId)` and refuses with the exact "<OtherPC> has a newer backup. Click Download, restore it in Tally, then upload again." message when the newest set is from the other PC, is newer than this PC's baseline (or this PC has no baseline), and has a different content fingerprint from this PC's baseline; refusal exits non-zero, leaves outbox untouched, and is logged.
- [ ] The other PC's human-readable name in the refusal message is derived from the manifest `machineName` (e.g. `john` renders as `John`), and the refusal names the PC that owns the newer backup.
- [ ] Upload is allowed when no archive sets exist, when the newest set came from this PC, when the newest set is not newer than this PC's baseline, or when the newest set's fingerprint equals this PC's baseline fingerprint; those cases proceed and publish normally.
- [ ] Two PCs uploading identical backup content do not permanently block each other: after one PC uploads and the other downloads and uploads the same content, subsequent legitimate uploads are still allowed.
- [ ] After a stale-upload refusal, completing Download on this PC and then uploading produces a new set normally (the download-then-recover workflow works end to end).
- [ ] The entrypoint-level test harness covers refusal, every allow case, baseline updates from both Upload and Download, identical-content uploads from two temp machine configs sharing one temp archive, and baseline persistence across restarts using seeded manifests with controlled `createdUtc` values.
