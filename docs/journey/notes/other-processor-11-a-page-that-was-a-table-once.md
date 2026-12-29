# A page that was a table once

2026-12-29, Intel macOS on Apple silicon

The faster way for a kernel's stores to its page tables let 10.13.6's Recovery panic in its first second, in one start of two: launchd was killed by an illegal instruction, though it had none.

Our monitor write-protects each page that the guest uses as a page table, and does the guest's stores there itself. That day's cut let stores pass that mean nothing to the processor, without the lock. One such store was "nothing there before, nothing there after". But macOS wipes a table with zeros before it gives the page back, and these stores were how the monitor learnt that the page wasn't a table any more. So it went on guarding pages that had long been given to programs. Zeroing them there with AVX, 32 bytes at once, was a store that the monitor doesn't do for tables, and it said so in the only way it had: as an illegal instruction.

Two changes. Zeros over zeros go the long way again. And a store of a kind that the monitor doesn't know, to a page that it still guards, is no longer refused: it drops all that it knows of that page as a table, and lets the store run. If the page is a table after all, the next use makes it one again.

18 starts on the Mac since, 12 of 10.13.6 and 6 of 10.15.7, and 6 of older ones, without a panic, and the count of such refusals is gone from the tallies. It wasn't only that day's fault: the tallies of 10.8.5, 10.11.6 and one start of all of 10.15.7 had a few before, which the slower path had caught. A test with the 15.6 kernel (`engine/test/reuse.c`) gives pages back and forth between tables and programs, but it never made the old engine fail; it stays as a check, not as proof.

What it taught: a count of "impossible" events in every run's tally pays. This one had been there, small, for days.
