# Multi-company, partial restore and TallyVault

Type: grilling
Status: open
Blocked by: 04

## Question

A snapshot captures every company folder. What happens at the edges of that?

- Is restore **all-or-nothing**, or can a single company be restored? If a shop has several companies, restoring one and not another may be the common case.
- What about a company **created after** the snapshot? It must not be wiped by a restore — how do we guarantee that?
- Do we take a **pre-restore snapshot** of the live data before overwriting it, so a mistaken restore is itself reversible? Where does it live, and does it count against retention?
- **TallyVault-encrypted** companies: can the file be copied and verified without the password? Does restore need different handling, and can we tell the operator "this company is encrypted, Tally will ask for the password"?
- What if a company is **open or locked** at restore time — refuse, wait, or offer to close Tally?

Resolution should state the restore rule in one sentence the runbook can quote.
