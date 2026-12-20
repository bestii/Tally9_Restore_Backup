# Snapshot engine and manifest

Type: task
Status: open
Blocked by: 01, 05

## Question

Build the core that everything else calls: take one snapshot, correctly, and prove it.

Scope:

- Discover the Tally Data path **without Tally running** (per the layout research), and enumerate company folders.
- Copy each company folder into a new snapshot directory **atomically** (staging + rename), preserving folder names verbatim.
- Write `manifest.json`: captured-at, Tally build, tool version, company list with per-file size and SHA-256, original data path, and the **gap report** — custom TDLs found on disk, TDL entries in `tally.ini`, licence location — each marked "detected, not included".
- Verify after copy: re-hash the destination and fail the snapshot if anything differs. A snapshot that cannot be verified is not a snapshot.
- Refuse to run while `tally.exe` is alive (return a distinct "Tally is open" result, not a generic error).
- Keep the copy step testable on the dev machine against a **fixture tree** that mimics the ERP 9 layout — this machine has no Tally.

Definition of done: runs against the fixture, produces a valid manifest, verifies its own copy, and has tests covering a truncated copy and a missing company folder.
