# A VM that is killed while it writes

2026-12-25 13:26 to 2026-12-26 05:31.

**The damage, solved.** A VM whose own system disk had become writable was killed with `kill -9` while it wrote. Everything it had synced was there, but `fsck_hfs` called the volume corrupt.

| Guess | How it was ruled out |
|---|---|
| Our file of changed blocks is left half written | The VMM writes the block first and its bit in the map after it. 40 writers killed on Linux: no finished write was lost |
| A repair at the next start is enough | macOS's own check still found damage after it, and one of three starts failed |

**Cause:** the guest's own records of files and free space, half written. macOS uses a journal against that, and our base has none, because nearly no VM writes to it.

**Cure:** the disk gets a journal at its first write, by the same call into the kernel that `diskutil enableJournal` makes. A start without writes pays nothing.
macOS's check then found nothing wrong at any of the 4 starts that came up after a kill, nor after a shutdown (`056.log` on 51740907341-ports). The first write took 0.50 s that way on a slow Mac; how much of it is the journal hasn't been measured.

**A start that seemed to end by itself: probably our test, not the VM.** In that same test one start of seven, the one after the second kill, counted as ended before the agent answered. The next one, with the same disk, was fine.

Our timing script gives up on a start when `pgrep` finds no VMM, and ends the program that waits for the VM one second later. The VMM's log of that start ends with "the check of the library cache's signature is on" (`vmm-lost2.err` on 51740907341-ports).
It prints that only when the VM's agent calls, so the VM was up. Had the call come before the script gave up, the start would most likely have counted as good. So `pgrep` probably missed a VMM that was running. This is read from one log and not yet seen happening; a script for it is written and hasn't run.

| Earlier lead | What became of it |
|---|---|
| The fault in Apple's kernel that chapter 3 describes | On Linux a kill just before doesn't make its moment longer: at most 7.0 µs after a kill, 5.3 calm. 1,200 starts of our own kernel, 600 of them right after a kill: none failed |
| A journal being replayed | The VM got past that, as its agent called |
| Another process still had the disk | The same |
