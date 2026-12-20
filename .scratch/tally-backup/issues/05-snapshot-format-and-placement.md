# Snapshot format and placement on disk

Type: grilling
Status: open
Blocked by: 01, 04

## Question

What does **one snapshot** look like on disk, exactly where does it live, and how does the cloud-synced copy interact with it?

- Folder-per-snapshot vs archive file? Naming scheme that a human can read (`2026-12-20T18-04-11`?) and that sorts correctly.
- The **manifest**: which fields? At minimum captured-at, Tally build, tool version, company list with file names/sizes/SHA-256, and the **gap report** (TDLs / `tally.ini` / licence found but not included). What else earns its place?
- **Atomicity**: write to a temp name and rename on success, so a half-written snapshot never looks valid. Where does staging happen — second drive, or `C:` first?
- **Cloud folder**: do we write the snapshot directly into the synced folder, or write locally and let the tool copy it in? What happens with online-only placeholder files, and should the cloud copy keep every version or only the latest (bandwidth and quota)?
- Does the snapshot preserve the company folder name verbatim (restore depends on it), and do we record the original path so a restore can put it back where Tally expects?

Resolution should be concrete enough that the *Snapshot engine and manifest* ticket can be implemented without further design.
