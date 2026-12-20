# Inventory the shop machine

Type: task
Status: open
Blocked by: none

## Question

What is actually on the shop machine? Nothing downstream can be sized or designed until these facts are recorded. This is the one ticket that needs the machine, not a decision.

Collect and record:

- **Tally ERP 9**: exact build/release number (Help → About), install directory, licence type and where the licence sits.
- **Data path**: the configured Data directory (it may have been moved off `C:`), plus every company folder name and its size in MB. Number of companies.
- **Second drive**: does it exist, what letter, how much free space?
- **Cloud**: which provider (OneDrive / Google Drive / Dropbox / other), is it installed and signed in, what is the local sync folder path, and is sync currently healthy?
- **Customisation**: custom TDLs present on disk, and the TDL entries in `tally.ini`.
- **Launch surface**: how staff actually start Tally — desktop shortcut, taskbar pin, Start menu, RDP session, or something else. This decides whether swapping the shortcut is enough.
- **Machine**: Windows version, RAM, free space on `C:`, whether it is on the internet, whether backups of any kind already run (Windows Backup, vendor tool).

Output: a facts file at `.scratch/tally-backup/facts/shop-machine.md`, and a one-line summary in this ticket's `## Answer`. Do not install anything or change any setting.
