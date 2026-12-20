# Tally ERP 9 on-disk layout and safe-copy rules

Type: research
Status: resolved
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

## Answer

- **Company folder contents (Tally.ERP 9):** 5-digit numeric folder (e.g. `10000`). Official required files are `Company.900`, `CmpSave.900`, `Manager.900`, `TranMgr.900`, and `LinkMgr.900`. State/lock files (`TSTATE.TSF`, `TMESSAGE.TSF`, `TACCESS.TSF`, `TEXCL.TSF`, plus `TUPDATE.TSF`/`TEXCEL.TSF` if present) **must be excluded** from backup copies and never overwritten on restore (per TallyHelp Error Code 32 and MAV guidance).
  - **Safe copy rule:** With Tally closed, copy every non-`.tsf` file in each company folder (capturing any release-specific files verbatim), exclude `*.tsf`, record exact filenames/hashes in `manifest.json`, and warn immediately if `Manager.900` or `TranMgr.900` is `<= 1 KB` (indicates corrupt/empty data per TallyHelp).
- **Data path discovery (no Tally running):**
  1. App's configured path (once set during inventory/setup).
  2. Parse uncommented `Data = ...` lines from `tally.ini` in the Tally install folder (ignoring `#` comments; defensively ignore `;`).
  3. Fallback to default `C:\Users\Public\Tally.ERP9\Data` only if it contains company folders; otherwise fail loudly.
- **Inventory-only items (NOT backed up):** Parse `tally.ini` for `User TDL` and `TDL = ...` entries plus scan install folder (depth 1–2) for `*.tdl`/`*.tcp` files; scan for `*.lic`, `tallycfg.tsf`, `*.dmp`, and the `Tallygatewayserver` service path. Note Account TDLs deployed via Tally.NET cannot be detected offline.
- **TallyVault:** Encrypts data and masks the company name in UI, but the **5-digit folder name stays visible** and raw filesystem copy/verify/restore needs **no password** when Tally is closed.
- **Restore rule:** With Tally closed, take a pre-restore snapshot, move the target live company folder aside, copy the snapshot's folder verbatim (no stale `.tsf` files), re-hash against `manifest.json`, and reopen Tally.
- **Must confirm on live shop machine:** exact file list inside real company folders on the shop's build; `tally.ini` location/comment syntax; which `.tsf` files persist after clean exit vs. Task Manager kill; exact licence file path/extension (and whether Gateway Server runs on the cracked build); TallyVault presence; any registry entries; and the 1 KB check on an empty company.

Full findings and citations: [research/01-erp9-disk-layout.md](../research/01-erp9-disk-layout.md).
