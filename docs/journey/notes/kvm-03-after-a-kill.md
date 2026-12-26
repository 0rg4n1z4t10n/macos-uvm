# A VM that is killed while it writes

2026-12-25 13:26 to 2026-12-26 07:15.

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
It prints that only when the VM's agent calls, so the VM was up. Had the call come before the script gave up, the start would most likely have counted as good. So `pgrep` probably missed a VMM that was running. This is read from one log. We haven't seen `pgrep` miss one since: on the last of six Macs it found the VMM in all 293 looks that ran to their end.

**The test on Macs, 26 December, 05:57 to 07:15** (`vmm/ports/058.sh`, run 51904901874). A VM was killed 1 to 4 s into heavy writing to its system disk and started again with the same disk. The script now follows the VMM's process id.
All 96 starts after a kill answered, half of all 102 within 3.03 s. If one start in seven really failed, we would have expected about 14 failures.

**What it cost: all six Macs.** Each one fell silent after 16 to 19 starts, so the planned 30 kills never finished on one Mac. We don't know whether the kills or the starts do that. GitHub's Macs are VMs themselves and were already known to get lost, about once in 13 VM starts, but these six lie closer together than chance would suggest.

| Earlier lead | What became of it |
|---|---|
| The fault in Apple's kernel that chapter 3 describes | On Linux a kill just before doesn't make its moment longer: at most 7.0 µs after a kill, 5.3 calm. 1,200 starts of our own kernel, 600 of them right after a kill: none failed |
| A journal being replayed | The VM got past that, as its agent called |
| Another process still had the disk | The same |

**Kills or starts?** Scripts that switch their VMs off (`SIGQUIT`) got further: 52 of them went past ten starts on one Mac and then either reached twenty (29) or lost their Mac before that (23). None of the six with `kill -9` reached twenty.
By chance that would happen about once in 80 times, so the kills are the likelier cause, though these VMs also wrote much more than most. Until it's known, no script does many `kill -9` on GitHub's Macs.

**`uvm kill` is gentler than this test.** It asks the VMM to switch the VM off, as do `uvm stop`, `uvm rm -f` and the end of `uvm run --rm` (`vmm/kvm/killtrace.sh`, every signal recorded on Linux with uvm 0.0.11 and a stand-in for the VMM, run 52009271355).
Only a VMM that doesn't react is killed, by the next start of any VM. If the guest never answered either, uvm 0.0.11 kills just the VMM's parent and leaves the VMM running.
