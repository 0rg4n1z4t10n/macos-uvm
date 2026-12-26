# Notes from the host files stream: macOS 26

26 December, from 04:50 UTC. macOS 26.7.3 (25G342) on GitHub's Intel Macs. Logs are on `vmm-logs/51899258129-hostbase`.

## It starts, but slower than recovery

- A VM on the host's own files started 15 times of 15 (`050.log`). The first command came after 4.42 s, with recovery's files after 3.04 s, middle of five each, in turns. On macOS 15 the two were level.
- **Dead end, the read-ahead list:** the list of what to read first is made per build, and the one we had was for 15.8.3. One made on that very Mac didn't help: 5.54 s.
- The time was lost between our first process and the mounted disk: about 1.7 s against 0.5 s. On macOS 26 the library cache kept its signature in one part, and the host's cache is six times recovery's.

## Why the signature stayed in one part there

- In two parts it is faster, but then programs run before the kernel has the hash of every page. The VMM tells the kernel not to enforce that for the library cache's own map, and it looked for one call in the kernel to do so.
- On macOS 26 that call wasn't found, so commands would have waited for the second part. One part was the lesser evil (kboot 131).
- **Found on Linux, without starting anything** (`vmm/hostbase/ci/region-calls.py`, run 51900970856): the compiler treats the same line of Apple's source in three ways. macOS 15 calls the function once. 26.0 calls it twice, for two
  maps. 26.7 has it written out in place, twice, so there is no call. The VMM now handles all three, and Apple's own `getter` says which field it is.

- **On Macs:** with the host's files the first command came 1 to 2.6 s sooner on three Macs, in 9 of 10 pairs, and later on a fourth, very slow one, in 3 of 4 pairs. That leaves 4.83 s against recovery's 4.56 on the last Mac, and 4.92 against
  4.09 on another. No program was killed in eight starts with 40 at once (`053.log`, `053-lost2.log` to `-lost4.log`).

## Nobody may signal process 1 any more

- `kill -USR1 1` is how a running VM was asked to hand process 1 over to Apple's `launchd`. On macOS 26 it says "Operation not permitted", also for root (`051.log`).
- Apple's public source says why: from 26 on, `cansignal_nomac()` in `bsd/kern/kern_sig.c` refuses every signal from a program to process 1. Up to 15 it refused only `SIGKILL`.
- Our process 1 is a few KB and starts `uvm-init` as its child, which does the work and may still be signalled. So `uvm-init launchd` asks that child. It works on older versions too, and one way for all is easier to keep.
- It would have been possible to change the check in the kernel. That would have been one more change to Apple's kernel for something that a different question solves.

- **It works:** 3 of 3 starts, with the host's files, their small part and recovery's, and `codesign -v` accepts Apple's `ls` and refuses a changed copy in each (`054.log`). Through `uvm`, `services:` with `code-signing`, `runner` and
  `disk-images` pass too, there 9.3 to 10.9 s after the command (`055.log`).

## More silent Macs, this time recorded

- At 05:04:32 a Mac went silent about a second after a VM had finished 40 programs at once (`051-lost1.log`, and `beacon.txt` on `vmm-logs/51899258129-beacon`). The last lists show the VM at 250 to 330% of a processor, nothing else busy, and
  no `hdiutil`. The same script went through on the next Mac.
- Four more Macs went silent in the same session, 053 three times and 054 once. For the first of them the list again shows one busy VM and nothing else.

## A test that gave up too early

- Our test script looked for the VMM by name with `pgrep` and gave a start up when one look found nothing. Another stream saw that such a look can miss a running program. The script now asks for the VMM's own process id, twice. The same single look
  also decided that a VM had stopped, so a second VM could start beside the first, which GitHub's Macs survive least. None of this stream's silent starts turned out to be that fault: three times our own list of files was wrong, once the
  first map took longer than the test's limit.
