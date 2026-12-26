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

**Still open: a start that ends by itself.** In that same test one start of seven, the one after the second kill, ended before the agent answered. The next one, with the same disk, was fine.
The VMM wrote no word about it, because it said nothing when a guest reset. It does now.

| Lead | What speaks for it | What speaks against it |
|---|---|---|
| The fault in Apple's kernel that chapter 3 describes | The tested version lacked our cure for it. On a calm Mac the dangerous moment once lasted 107 µs, otherwise 3 to 7 (`129.log`) | On Linux a kill just before doesn't make it longer: at most 7.0 µs after a kill, 5.3 calm. No start of our own kernel failed: 600 right after a kill, 600 calm, half of each without the cure |
| The disk's state, a journal being replayed | It happened only after writes to the system disk | The other four starts after a kill had the same kind of disk |
| Another process still had the disk | A killed process can keep its files for a moment after it is gone from the list | The VMM says so when it has to wait for the disk, and it didn't |

So it is unexplained. `vmm/ports/058.sh` keeps the disk from before such a start and tries it again; it needs a Mac and hasn't run. `uvm` starts a VM once more when it resets, so a user would see a slower start.
