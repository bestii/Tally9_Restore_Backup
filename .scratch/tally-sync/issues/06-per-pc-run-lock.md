# 06: Per-PC run lock

**What to build:** Only one Tally Sync operation can run at a time on a given PC. A second Upload or Download started while another is running exits immediately with a clear message and changes nothing; the lock is held by the operating system so closing the window, killing the process, or crashing never leaves the PC permanently locked.

**Blocked by:** 01 Upload a Tally backup into the Dropbox archive; 02 Download the newest archive set into the restore folder

**Status:** ready-for-agent

- [ ] Upload and Download acquire the same per-PC lock from the local state area before doing any work and hold it for the whole run; the lock is never stored in Dropbox.
- [ ] A concurrent Upload+Upload, Upload+Download, or Download+Download run exits non-zero with the exact "Tally Sync is already running on this PC. Wait for it to finish, then try again." message and performs no changes to outbox, restore, archive, or state.
- [ ] The lock is enforced through an OS-owned exclusive handle/lock so it is released automatically when the owning process exits, is killed, or crashes; a fresh process can acquire it and complete normally afterward.
- [ ] Locks are independent per PC: two machine configs pointing at different local state folders can run at the same time against the same shared Dropbox archive without blocking each other on the local lock.
- [ ] Logging records the contention refusal without interfering with the active run's state, and the first run completes successfully when a second run is refused.
- [ ] The entrypoint-level test harness covers contention by launching overlapping child processes or having a helper hold the lock, verifies the second run's exit code and message and absence of filesystem/state changes, then verifies lock release after the holder exits or is force-terminated.
