# One-page runbook

Type: task
Status: open
Blocked by: 13

## Question

Write the one page a non-technical operator keeps. It has to be true to what actually shipped, so it comes last.

Contents:

- **What normal looks like** — the tray icon and its meaning, how often backups happen, where they go.
- **"Is my data safe?"** — the one-glance answer, and what "3 days since last backup" means.
- **Backup now** — when to use it, and why it refuses while Tally is open.
- **Restore latest** — the steps, what it will and will not bring back, and the warning that anything entered since the snapshot is lost.
- **When it's red** — what to check first (second drive plugged in? cloud signed in?), who to call, what to send them.
- **The gap note** — plainly: custom TDLs and settings are *not* in the backup; here is the list of what that means for this shop.

Definition of done: a single page, no jargon, verified against the shipped behaviour on site, and readable by someone who has never opened a command prompt.
