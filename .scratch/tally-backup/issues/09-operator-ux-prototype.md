# Operator UX: tray states and restore confirmation

Type: prototype
Status: open
Blocked by: none

## Question

What does the non-technical operator actually see and do? Raise the fidelity with a rough, cheap artifact to react to — a mockup or a tiny stub, not a finished UI.

Cover:

- **Tray icon states**: protected / N days since last backup / backup failed / backup in progress. How does each look at 16px, and what does hovering say?
- **"Backup now"** flow, including the case where Tally is still open.
- **Restore flow** — "latest snapshot only, behind a large confirmation". Exactly what wording? What shows the operator *which* snapshot they are about to apply (timestamp, company names, age in days)? What is the deliberate second step that stops a mis-click — typed word, hold-to-confirm, PIN, checkbox? What does the app say *after* restore, and does it tell them to reopen Tally?
- **The failure state**: what a red icon plus a toast should say so someone who does not know what a `.900` file is still understands "call someone".

Deliverable: a prototype linked from this ticket as an asset, plus the wording captured in the `## Answer`.
