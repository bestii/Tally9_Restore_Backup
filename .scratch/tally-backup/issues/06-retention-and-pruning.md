# Retention and pruning

Type: grilling
Status: open
Blocked by: 04

## Question

How many snapshots do we keep — on the second drive and in the cloud folder — and what deletes the rest?

- Daily keep count, weekly keep count, monthly keep? Or simply "last N snapshots"?
- Multiple backups in one day (staff open and close Tally several times): dedupe to one per day, or keep them all?
- Does pruning run automatically at backup time, or only on explicit action? Automatic deletion is the one place a backup tool can destroy value.
- Disk budget: what happens when the second drive fills — prune oldest, or **stop backing up and shout**? (Never silently continue.)
- What must *never* be pruned: the last known good snapshot, and the most recent snapshot before a restore.
- Where does the cloud folder's version count come from — our pruning, or the provider's own version history?

Resolution should give one rule a non-technical operator could state out loud ("it keeps the last 14 days plus one per month").
