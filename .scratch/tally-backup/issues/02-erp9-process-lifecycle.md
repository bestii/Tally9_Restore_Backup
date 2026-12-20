# Tally ERP 9 process lifecycle for the exit launcher

Type: research
Status: open
Blocked by: none

## Question

When a user launches and uses Tally ERP 9 on Windows, what process(es) actually run — and how can a small launcher reliably know the user has *finished* with Tally?

Specifically:

- Is it a single `tally.exe` for the whole session, or does it spawn children, or **relaunch itself** (e.g. on company load, report viewer, online features, licence/activation state changes)?
- What does the process tree look like after the user closes the window, versus after a crash, versus after a force-kill from Task Manager?
- Can multiple instances run at once, and does that change the answer?
- What is the reliable wait primitive: wait on the process handle, wait on the window, poll for absence, or something else? What are the failure modes of each?
- Any known pitfalls: UAC elevation, RDP sessions, Tally running as a service, antivirus interference, the process outliving its window.

Deliverable: a findings file recommending **one** wait condition the launcher should use, with the fallback for when that condition is unreliable, each claim cited.
