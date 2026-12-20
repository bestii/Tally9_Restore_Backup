# Research: Tally ERP 9 on-disk layout and safe-copy rules

- **Ticket:** [01 — Tally ERP 9 on-disk layout and safe-copy rules](../issues/01-erp9-disk-layout.md)
- **Date:** 2026-12-20
- **Scope:** file roles, data path discovery, lock/state files, TDL / `tally.ini` / licence detection, TallyVault behaviour, restore rules, and open questions needing a live machine.
- **Method:** primary sources from official Tally Help (`help.tallysolutions.com`). Where Tally Help covers TallyPrime alongside ERP 9 or is silent on an ERP 9 detail, this is explicitly noted with confidence labels (**[high]** = explicit Tally.ERP 9 / TallyHelp table row; **[medium]** = TallyHelp general/TallyPrime doc consistent with ERP 9; **[unverified on live ERP 9]** = must confirm on the shop machine).

---

## 1. Company folder naming and contents

Official TallyHelp documents that **Tally 9 / Tally.ERP 9 / TallyPrime (pre-3.0)** use a **5-digit numeric folder** per company under the configured Data path (e.g., `10000`, `10001`, `00099`). TallyPrime 3.0+ migrated to 6-digit folder names and `.1800` extensions to break backwards compatibility ([Data Migration FAQ — Data Structures](https://help.tallysolutions.com/data-migration-faq/)).

Inside one **Tally.ERP 9** company folder, the official **Data Structures in TallyPrime** comparison table lists the following exact files under the `Tally 9/Tally.ERP9/TallyPrime` column:

| File | Role (per official table) | Confidence | Backup rule | Restore rule |
|---|---|---|---|---|
| `Company.900` | Company profile, Security Control info, and F11 features | **[high]** | **COPY (required)** | **RESTORE (required)** |
| `CmpSave.900` | Saved company metadata companion | **[high]** | **COPY (required)** | **RESTORE (required)** |
| `Manager.900` | Masters (ledgers, stock items, groups, etc.) | **[high]** | **COPY (required)**; sanity-check size > 1 KB (1 KB indicates corrupt/empty per MAV doc) | **RESTORE (required)** |
| `TranMgr.900` | Transactions (vouchers) | **[high]** | **COPY (required)**; sanity-check size > 1 KB (1 KB indicates Error Code 0 / corrupt per FAQ) | **RESTORE (required)** |
| `LinkMgr.900` | Link master data (bill-wise details, order references, etc.) | **[high]** | **COPY (required)** | **RESTORE (required)** |
| `TSTATE.TSF` | State of the database | **[high]** | **EXCLUDE** (per Tally's backup/Error Code 32 guidance) | **Do not overwrite from stale backup; clear only during repair/restore per Tally MAV guidance** |
| `TMESSAGE.TSF` | Message queue for updating database | **[high]** | **EXCLUDE** | **Clear/rename only on corruption/restore** (Tally MAV doc advises deleting state `.TSF`s and renaming `Tmessage.TSF` for advanced repair) |
| `TACCESS.TSF` | Multi-client synchronization access file | **[high]** | **EXCLUDE** | **EXCLUDE / clear before restore** |
| `TEXCL.TSF` | Exclusive-access lock file (migration, repair, split, rollback) | **[high]** | **EXCLUDE** | **EXCLUDE / clear before restore** |
| `TUPDATE.TSF` / `TEXCEL.TSF` | Mentioned in TallyHelp MAV repair docs (TallyPrime 2.1+ lists `TUPDATE.TSF` explicitly; ERP 9 presence varies by release) | **[medium]** | **EXCLUDE** (exclude all `*.TSF` from snapshot copy) | **Clear if present before restoring clean company folder** |
| Any other `*.900` or files inside the company folder | Release- or feature-specific company files (e.g. later ERP 9 builds or add-on files) | **[unverified on live ERP 9]** | **COPY** (safe default: copy everything in the company folder *except* `*.tsf`, and record exact filenames in `manifest.json`) | **RESTORE** verbatim |

**Sources:**
- [Data Migration FAQ — Data Structures in TallyPrime](https://help.tallysolutions.com/data-migration-faq/) (authoritative column for `Tally 9/Tally.ERP9/TallyPrime`, plus Error Code 0 when `TranMgr.900` is 1 KB)
- [Memory Access Violation (MAV) Errors](https://help.tallysolutions.com/memory-access-violation-errors/) (`Manager.900` 1 KB rule; list of `.TSF` files cleared during advanced repair)
- [Error Code 32](https://help.tallysolutions.com/error-code-32/) & [tmessage.tsf, tstate.tsf, and tstate.tsf error code 32](https://help.tallysolutions.com/tmessage-tsf-tstate-tsf-and-tstate-tsf-error-code-32/) (explicitly advise excluding `*.tsf` from third-party backup tools so locks/conflicts do not break Tally)
- [Auto Backup Using Cobian Backup](https://help.tallysolutions.com/auto-backup-your-tallyprime-data-using-cobian-backup/) (official instruction to exclude `*.tsf` when copying a data folder)

### Copy rule (summary)

Since our tool **only runs when Tally is closed** (standing decision), copy **every non-`.tsf` file** in each company folder (which guarantees `Company.900`, `CmpSave.900`, `Manager.900`, `TranMgr.900`, `LinkMgr.900`, plus any release-specific data file we cannot enumerate without the live build), and **exclude `*.tsf`** (or at minimum record whether any `.tsf` files were present with non-zero size as a warning in the manifest).

---

## 2. Discovering the configured Data path without Tally running

Official Tally.ERP 9 documentation:

- **Default Data directory:** `C:\Users\Public\Tally.ERP9\Data` ([Data Configuration](https://help.tallysolutions.com/article/Tally.ERP9/Maintaining_Company_Data/F12_Config/data_configuration.htm)).
- **Default install & config directory:** `C:\Program Files\Tally.ERP9` (contains `tally.ini` by default; `Data Configuration` calls it "Location of configuration file", default `C:\Program Files\Tally.ERP9`). Note that shops frequently install to `C:\Tally.ERP9` or `D:\Tally.ERP9` instead.
- **How Tally stores the path:** `tally.ini` inside the Tally application directory (or configured config path). Multiple locations may be present; lines prefixed with `#` (or commented) are ignored ([Data Configuration](https://help.tallysolutions.com/article/Tally.ERP9/Maintaining_Company_Data/F12_Config/data_configuration.htm), [Data Migration FAQ — "Data path specified for more than one Tally.ini"](https://help.tallysolutions.com/data-migration-faq/)).
- **Example key:** `Data = <path>` (standard `.ini` key) and `Default Companies = Yes/No`, `Load = <company number>` ([What is the Overall Perspective on Tally Technology?](https://help.tallysolutions.com/?s=tally.ini+Data+Default+Companies+License)).
- **Note on comments/syntax:** `Data Configuration` specifically states: *"When multiple locations are specified in the Location of data files, add `#` before the location to comment the path."* **[high]** Also handle `;` as a comment prefix defensively when parsing, and verify exact `tally.ini` syntax on the shop machine.
- **Discovery order without Tally running:**
  1. Configured path stored by our backup app (from initial setup / inventory ticket — canonical source once set).
  2. Read `tally.ini` from the known Tally install folder (from shortcut target of Tally.exe, or fallback scan of `C:\Program Files\Tally.ERP9`, `C:\Program Files (x86)\Tally.ERP9`, `C:\Tally.ERP9`).
  3. Parse uncommented `Data = ...` lines in `tally.ini`.
  4. If missing, fall back to `C:\Users\Public\Tally.ERP9\Data` **only if it contains company folders** — otherwise fail loudly rather than backing up an empty folder.

Registry storage for the Data path: **[unverified on live ERP 9]** — official ERP 9 docs point to `tally.ini`, not the registry. Confirm during [Inventory the shop machine](../issues/04-inventory-shop-machine.md).

---

## 3. Open/close behaviour and stale lock detection

What TallyHelp confirms:

- Tally keeps `.900` and `.tsf` files open/locked while running; external tools accessing them trigger **Error Code 32** ([Error Code 32](https://help.tallysolutions.com/error-code-32/)).
- `TEXCL.TSF` is created/used for exclusive operations (migration, repair, split) and **recovery when the product terminates abruptly during a transaction (rollback)** ([Data Migration FAQ](https://help.tallysolutions.com/data-migration-faq/)).
- When `tally.exe` exits normally, no process holds locks on the `.900` / `.tsf` files.

How to tell **closed cleanly** from **crashed / stale lock left behind**:

1. **Primary check:** No `tally.exe` process is running (see [02 — process lifecycle](./02-erp9-process-lifecycle.md)).
2. **Secondary check (file locks):** Attempt to open key `.900` files (`Company.900`, `Manager.900`, `TranMgr.900`) for read with exclusive-check or wait briefly (retry loop) if a sharing violation (`ERROR_SHARING_VIOLATION` / WinError 32) occurs right after process exit.
3. **Stale `.TSF` check (warning, not proof of open):** If `tally.exe` is *gone* and no process holds sharing locks, leftover `TSTATE.TSF` / `TMESSAGE.TSF` / `TEXCL.TSF` / `TACCESS.TSF` files on disk indicate either normal leftover state files or an abrupt exit. **Exact deletion/persistence of each `.TSF` on clean exit vs. crash is [unverified on live ERP 9]** and must be checked on site (On-site verification item 6).
4. **Sanity check after copy:** Verify `Manager.900` > 1 KB and `TranMgr.900` > 1 KB (per TallyHelp's Error Code 0 and MAV articles); if either is ≤ 1 KB, flag the snapshot as **suspect/corrupt warning** immediately rather than calling it healthy.

---

## 4. Custom TDLs, `tally.ini`, and licence files (inventory only — NOT backed up)

### Custom TDLs and `tally.ini`

- Configured via **F12: Configure → Product & Features → F4: Manage Local TDL** ([Product and Features](https://help.tallysolutions.com/article/Tally.ERP9/Maintaining_Company_Data/F12_Config/TDL_Configuration.htm)).
- Stored in `tally.ini` using:
  - `User TDL = Yes` / `No` (if `No`, Tally ignores `TDL` entries in `tally.ini`)
  - `TDL = <path\to\file.tdl>` (or `.tcp` compiled TDL — [TDL FAQ / Migration FAQ](https://help.tallysolutions.com/data-migration-faq/))
  - **Source:** [What is the Overall Perspective on Tally Technology?](https://help.tallysolutions.com/?s=tallycfg.tsf+OR+tally.ini+TDL+User+TDL) and [Generic Operations Actions in TDL](https://help.tallysolutions.com/?s=tally.exe+command+line+multiple+instances) (`WriteINI : "C:\Tally.ERP9\tally.ini" : "TALLY" : "UserTDL" : "Yes"`). **[high]**
- Also check for **Account TDLs** deployed via Tally.NET Control Centre (not in local `tally.ini` — cannot be reliably detected offline; note as a limitation in the manifest).
- **Inventory rule:** parse `tally.ini` for `User TDL` and all `TDL =` lines (recording whether each referenced file exists on disk and its size), plus scan the Tally install directory (depth 1–2) for `*.tdl` and `*.tcp` files not listed in `tally.ini`. Record everything in `manifest.json` under `gap_report` as **"detected, not included"**.

### Licence files and Tally Gateway Server

- In Tally.ERP 9, licensing is served by **Tally Gateway Server** (`Tallygatewayserver.exe`, Windows service) ([Licensing FAQ](https://help.tallysolutions.com/article/Tally.ERP9/Licensing/licensing-faq.htm)).
- Release **6.6.1** removed configuring a license via a direct license file path, requiring a Gateway Server connection instead ([Licensing FAQ #26](https://help.tallysolutions.com/article/Tally.ERP9/Licensing/licensing-faq.htm)).
- Exact licence file extension/name (historically `tally.lic` / `tallycfg.tsf` / `tally.req` in older ERP 9 releases) and any registry keys used by Tally Gateway Server are **[unverified on live ERP 9]** — do not hardcode a single filename. During inventory, scan the Tally install folder for `*.lic`, `tallycfg.tsf`, `*.dmp`, and check for the `Tallygatewayserver` service path via SCM/WMI; record findings in the manifest as **"detected, not included"**.

---

## 5. TallyVault behaviour

From [Set TallyVault for Your Company](https://help.tallysolutions.com/tallyvault-for-company-tally/) (TallyHelp; consistent with ERP 9):

- TallyVault encrypts company data **including the company name** and transaction details.
- On disk, the **company folder number remains visible and unchanged** (e.g., `10000`, `10001`). Inside Tally's Select Company list, the company name appears as asterisks (`******`) beside the company number.
- Because folder names remain numeric and our backup copies raw files **at the filesystem level while Tally is closed**, **no TallyVault password is needed to copy, hash, verify, or restore the folder** (unlike Tally's *in-app* backup, which asks for the TallyVault password — per [TallyHelp Backup & Restore search result](https://help.tallysolutions.com/?s=TallyVault+Tally.ERP+9+data+folder)).
- **Interrupted Vault setup edge case:** If antivirus or power loss interrupts setting/altering TallyVault, TallyHelp notes the company may sit in either the existing folder or a **Temp company folder**. Do not silently discard unexpected non-5-digit folders if encountered; log them in the manifest as warnings.
- **Detection:** Confirming whether a folder is TallyVault-encrypted *without* opening Tally is **[unverified on live ERP 9]** (likely visible only by inspecting `Company.900` headers or asking the owner during inventory). Flag for [Multi-company, partial restore and TallyVault](../issues/08-multi-company-partial-restore-vault.md) and on-site verification.

---

## 6. Correct restore procedure (filesystem-level)

Because our snapshots are raw company folders (not Tally's proprietary `.001`/`TBK900` archives), restoring is a clean folder replacement:

1. **Ensure Tally is completely closed** (no `tally.exe` process running; no sharing lock on destination `.900` files).
2. **Take a pre-restore safety snapshot** of the current live Data folder (or at least the company folder(s) being replaced) to a separate location.
3. **Preserve newer companies** (exact policy settled in ticket 08): never blindly delete the whole Data directory. Replace **only** the targeted 5-digit company folder(s).
4. **Move/rename the existing live company folder aside** (e.g. to a staging/backup location) rather than deleting in place — avoids half-deleted state if anything fails mid-restore.
5. **Copy the snapshot's company folder verbatim** (same 5-digit numeric folder name, e.g. `10000`) into the recorded original Data path.
6. **Ensure no stale `.tsf` files** sit inside the restored folder (they were excluded at backup time; do not merge old live `.tsf` files back into the restored folder).
7. **Post-restore verification:** re-hash every restored file against `manifest.json`'s SHA-256 values and check `Manager.900` / `TranMgr.900` > 1 KB.
8. **Reopen Tally:** Tally discovers companies automatically by scanning the configured Data path for numeric company folders. (If `Default Companies = Yes` in `tally.ini` pointed at a company whose folder is unchanged, it loads directly; otherwise the user picks it from **Select Company**.)

**Restore warning for operators:** If a restored folder is from an older release than the Tally binary installed, or vice versa, Tally may prompt for migration or refuse to open ([Data Migration FAQ](https://help.tallysolutions.com/data-migration-faq/)). Since this effort restores in place on the same ERP 9 build, record the Tally build in `manifest.json` and warn if it doesn't match.

---

## 7. Open questions requiring a live Tally.ERP 9 machine

Add/verify these during [Inventory the shop machine](../issues/04-inventory-shop-machine.md) and [On-site verification](../issues/13-on-site-verification.md):

1. Exact list of **every file extension/name** inside each real company folder on the shop's exact ERP 9 build (to confirm whether anything beyond `Company.900`, `CmpSave.900`, `Manager.900`, `TranMgr.900`, `LinkMgr.900` exists).
2. Exact **`tally.ini` location, comment character (`#` vs `;`), and key formatting** on that build.
3. Which **`.TSF` files remain on disk** after a *clean* Tally exit vs. after a *Task Manager kill* (and whether copying/excluding them makes any difference on reopen).
4. Exact **licence file path/extension** (and whether Tally Gateway Server service exists on this cracked/shop build).
5. Whether any company uses **TallyVault** (and whether a test restore opens cleanly after asking for the password).
6. Whether Tally.ERP 9 writes any **data path or metadata to the Windows registry** on that build.
7. Whether **Zero-byte / 1 KB check** holds true for an empty-but-valid newly created company vs. a corrupt one.

---

## Sources

Primary sources (all accessed 2026-12-20):

- TallyHelp — Tally.ERP 9 Data Configuration — https://help.tallysolutions.com/article/Tally.ERP9/Maintaining_Company_Data/F12_Config/data_configuration.htm
- TallyHelp — Tally.ERP 9 Product and Features (Local TDLs) — https://help.tallysolutions.com/article/Tally.ERP9/Maintaining_Company_Data/F12_Config/TDL_Configuration.htm
- TallyHelp — Tally.ERP 9 Licensing FAQ — https://help.tallysolutions.com/article/Tally.ERP9/Licensing/licensing-faq.htm
- TallyHelp — Data Migration FAQ (Data Structures table, Error Code 0, multiple Tally.ini paths, 5-digit vs 6-digit folders) — https://help.tallysolutions.com/data-migration-faq/
- TallyHelp — Memory Access Violation (MAV) Errors (`Manager.900`, `.TSF` repair list) — https://help.tallysolutions.com/memory-access-violation-errors/
- TallyHelp — Error Code 32 — https://help.tallysolutions.com/error-code-32/
- TallyHelp — `tmessage.tsf`, `tstate.tsf`, and `tstate.tsf` error code 32 — https://help.tallysolutions.com/tmessage-tsf-tstate-tsf-and-tstate-tsf-error-code-32/
- TallyHelp — Auto Backup Your TallyPrime Data Using Cobian Backup (exclude `*.tsf`) — https://help.tallysolutions.com/auto-backup-your-tallyprime-data-using-cobian-backup/
- TallyHelp — Set TallyVault for Your Company — https://help.tallysolutions.com/tallyvault-for-company-tally/
- TallyHelp search snippets (official domain) for `tally.ini` `TDL` / `User TDL` / `Default Companies` / `WriteINI` — https://help.tallysolutions.com/?s=tallycfg.tsf+OR+tally.ini+TDL+User+TDL · https://help.tallysolutions.com/?s=tally.ini+Data+Default+Companies+License
