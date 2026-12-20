# Restore flow

Type: task
Status: open
Blocked by: 08, 09, 10

## Question

Implement restore: the latest snapshot back over live data, safely enough that a non-technical operator cannot lose work by mis-clicking.

Scope:

- **Latest only** in the UI; older snapshots reachable only by the owner (out of the normal path).
- **Pre-restore snapshot** of live data, taken automatically, so the restore itself is reversible.
- **Confirmation** per the operator UX prototype — shows snapshot age and company names, requires the deliberate second step.
- **Tally-closed guard**: refuse to restore while `tally.exe` is alive; explain what to do.
- Swap company folders back to the recorded original path, preserving companies created after the snapshot (per *Multi-company, partial restore and TallyVault*).
- Post-restore verification: re-hash restored files against the manifest, and report clearly if they differ.
- Log the whole operation to a file the operator can send to a developer.

Definition of done: against the fixture, restore returns the data to a known earlier state, leaves newer companies intact, creates the pre-restore snapshot, and refuses cleanly when Tally is "running" (simulated).
