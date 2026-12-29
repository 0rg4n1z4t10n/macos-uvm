# A whole Intel macOS on Apple silicon

28 and 29 December 2026.

Until now only Apple's recovery systems ran: small, read-only by design, made for one job. A whole Intel macOS is 489,250 files in one package of 7.5 GB, inside a disk image, inside another package.

**What Apple's installer does, and what we need of it.** Its installer wants a Mac that it knows, a restart, and services that a VM hasn't got. What it does with the system itself is small: unpack one package, copy a template for the second volume, make a cache. So the recovery in the VM does just that, with Apple's own tools: `newfs_hfs`, `ditto`, `update_dyld_shared_cache`, `kextcache`. We guessed 10 to 25 minutes. It took 108 seconds.

**The first desktop** came in the first try, forty seconds after the start; the second start had it within ten.

**Three things went wrong around it:**

- Apple's `pkgutil` calls every package "invalid" inside a sandbox, Apple's own too, since it can't ask the service that knows the roots. 7.7 GB were thrown away. Now a script checks the same chain by itself, up to Apple's root by that root's own sum.
- In the middle of the desktop stood a question: "The disk you inserted was not readable by this computer." That was our own small disk, which carries the agent's commands. Apple's disk service is public source; it asks only about disks on which it knows nothing. One table of partitions with a kind that Apple itself keeps out of sight, and it's quiet.
- Terminal wouldn't open. The user had number 502, and our test spoke to 501.

**A find on the way back in time.** The start script of every recovery from 10.7 to 10.12 calls a file that doesn't exist on it: a hook for Apple's own network installations, right after the window server. A program under that name comes up in place of the language window, and nothing of Apple's needs a change.

**10.8.5 and 10.7.5.** Mountain Lion came to a shell at the first try. Lion stopped after a fifth of a second: its driver for the processor's power states uses an instruction, MONITOR, without asking whether the processor has it. Ours says no. With that one driver left out, Lion answers too.

**Waiting again.** Terminal opened in 10.11.6 after 35 s, and for half of that the VM did nothing at all. One line in the log gave it away, at second 30.4: "Missing Bluetooth Controller Transport!" The window server of those years waits until every driver has settled, and Bluetooth's looks for its chip for half a minute. In 10.15 it was the language window that waited for Bluetooth, three times. A Mac without Bluetooth isn't something that Apple had to think of.

**A lesson in linkers.** The VMM for the Mac is linked on Linux. With LLVM's linker in place of Apple's it broke twice within minutes: lists that end at a segment's end got longer, as that linker rounds the end up, and the names of methods in the Swift part pointed to nowhere. Apple's own linker, which others build for Linux, does both right.

**One start in many.** In one start of 10.12.6 Terminal never came. The log had a single line: an unknown instruction at an address that ends in `ffd`. That instruction is an ordinary one, but it lies across two pages. One processor asked for the second page's text and found it missing; by the time the engine looked why, another processor had brought it in. The engine concluded that the page must lie outside of the memory, and gave the instruction to a small interpreter that doesn't know it. The program was told that its own code was illegal. Asking twice cures it.

**A clock that stood still.** Lion's clock ran ten times slow in our VM, so its two waits of five seconds took a minute. The first cure gave it exactly the thousand million ticks a second that our processor's clock has, and Lion stopped dead after 46 ms. Its kernel turns ticks into nanoseconds with a factor of 2^32 times 1 GHz over the clock's rate, in a number of 32 bits. At exactly 1 GHz that is one more than fits, so the factor was 0 and no time ever passed. Apple's source knows it, "TSC is too slow", and has a second way for slow processors, but only in the 32-bit kernel. No 64-bit Mac was ever that slow. Now its clock ticks twice for each nanosecond.

**How a system knows that it is a recovery.** Terminal of Mojave's recovery ended itself in each of eight starts: its text library called another one, for letters drawn as SVG, that a recovery doesn't have. Terminal of High Sierra's never ended and never showed a window: the font service ended every ten seconds, as it wanted a sandbox for which a recovery has no rules. Two faults, one cause. Both ask beforehand whether this is a recovery, and both ask by one flag: can the disk under `/` be written? Ours could, since we had thrown out the 25 small memory disks that Apple lays over a read-only one. A cut that saved two seconds had told the system that it was a full macOS. Now one memory disk does the work of the 25, and the system's stays read-only.

**One disk instead of sixteen.** Apple's script lays a small memory disk over each folder that a recovery writes to, one after the other, and that takes seconds. One disk over the parent folder should do. The first form of it made Yosemite worse, not better: no shell in 85 s. We had copied Apple's own option for these disks, which lets the folders below shine through. They do, and so does their being read-only: whoever wrote into such a folder was refused, launchd first of all. Yosemite also killed our copying program in the middle, a different one lives. With both put right it shows its shell after 8.8 s, against 11 to 12.

**A processor from the future.** Snow Leopard's kernel, out of Apple's own update, stopped after 59 ms without a word: the panic came before the serial line was ready. The addresses on its stack, looked up in Apple's own list of names, said it: `cpuid_set_info`, "Unsupported CPU". We had shown it an Ivy Bridge, which came a year after it.
