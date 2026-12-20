# On-site verification on the shop machine

Type: task
Status: open
Blocked by: 04, 10, 11, 12

## Question

Prove it on the real machine — this is the ticket that turns "it works on a fixture" into "the books reopen".

Checklist:

1. Install the exe, swap the Tally shortcuts, confirm Tally still starts normally through the launcher and staff see no difference.
2. Open a company, make a **marked test entry** (a ledger or voucher named so it is obviously a test), close Tally. Confirm a snapshot appears, verifies, and lands on the second drive *and* in the cloud folder.
3. Confirm the **gap report** matches reality — the TDLs and licence the inventory found are the ones listed as not included.
4. Run **Restore latest**, confirm the test entry is gone and the company opens in Tally with balances and reports intact.
5. Confirm the **pre-restore snapshot** exists and would itself restore.
6. Kill Tally with Task Manager instead of closing it, and confirm the tool still ends up with a usable snapshot (or fails loudly — record which).
7. Reboot the machine and confirm the tray app comes back and still says "protected".
8. Record timings: snapshot duration, size on disk, cloud upload time.

Output: a filled-in checklist in this ticket's `## Answer`, plus any defects filed as new tickets. Anything that only a live Tally can answer from the layout research gets answered here.
