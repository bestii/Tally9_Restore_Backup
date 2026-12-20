# Tally ERP 9 on-disk layout and safe-copy rules

Type: research
Status: open
Blocked by: none

## Question

What exactly lives on disk for a Tally ERP 9 installation, and which files must a backup capture for a company to reopen intact?

Specifically:

- What files make up **one company's data folder**? Extensions and roles — main data file(s), index files, temp/lock files that must *not* be copied or are irrelevant.
- Where is the **configured Data path** stored (registry / ini / config), and how can it be discovered *without* Tally running? Note that shops frequently move it off `C:`.
- What does Tally do to those files on **open and close**? Which lock files appear, and how do you tell "closed cleanly" from "crashed / stale lock left behind"?
- Where do **custom TDLs** live, and how does `tally.ini` reference them? Where do **licence** files and registry keys live? (Detection only — we report these, we do not back them up.)
- What does **TallyVault** do to a company folder on disk — does the folder or file naming change?
- What is the correct **restore procedure**: where to drop the folder back, what to remove first, how Tally discovers/reloads a company, and what stale state must be cleared.

Deliverable: a findings file with a table of file roles and a recommended copy/restore rule per role, each claim cited to a primary source (official Tally documentation or help). Flag anything that can only be confirmed on a live machine — that goes to the on-site verification ticket.
