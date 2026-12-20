# Failure handling and catch-up

Type: grilling
Status: open
Blocked by: none

## Question

The on-close backup fails — second drive unplugged, cloud folder missing, disk full, Tally crashed and left a stale lock — and staff close the window and walk away. What does the tool do?

- How does a non-technical operator learn the backup failed *before* they need it? Tray badge, Windows toast, a warning when Tally next launches, all three?
- Is there **catch-up**: retry at next launch, and does the next successful backup replace the missed one or just move on?
- What is the minimum visible state so someone can answer "is my data safe?" in one glance — and what does "safe" mean when the last good snapshot is 6 days old?
- What happens when staff press **Backup now while Tally is open**? Refuse with an explanation, queue a backup for Tally's exit, or something else?
- What gets written to a log a non-technical person could hand to a developer, without leaking licence or company data?

Resolution should define the exact set of operator-visible states (protected / stale / failed / in progress) that the *Operator UX: tray states and restore confirmation* ticket then designs against.
