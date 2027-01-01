# Translations kept between starts

*Intel macOS on Apple silicon, 28 December 2026*

An Intel kernel on an ARM processor pays at every start for the translation of the same code. Rosetta doesn't: it keeps what it translated. So our engine should too.

**What we found.** The engine already had nearly all of it. A block of translated code that died, because its page was written to or its process ended, comes back if the guest's bytes at its address are what they were. So a file with the code cache of an earlier start needs no format, no list of places to correct and no trust in what it was made from: read it, call each block in it dead, and the engine's own check decides one by one. Branches between blocks stay as they are, because a branch into a block that isn't back ends in the dead block's trap.

- **One stop for a page:** each block that comes back costs a stop of the guest. So when one does, the others of its page come too: 11,291 blocks in 642 stops.
- **The key was the trap.** A block belongs to a set of page tables. The kernel starts with one set and goes on with another, and at first the early set took the later one's blocks, so that 95 came back and 11,446 were translated again. Now a set in the kernel only takes blocks that had its own number, which is an address that is the same in each start.

| Kernel, processors | Translated, first start | With the file | Came back | Stops | Whole start, emulated |
|---|---|---|---|---|---|
| 10.9.5, 1 | 11,452 | 389 | 11,291 | 642 | 23.7 s, then 15.0 |
| 10.9.5, 4 | 11,442 | 405 | 11,319 | 645 | 25.5 s, then 16.2 |
| 15.6, 1 | 17,040 | 645 | 17,168 | 1,070 | 35.4 s, then 21.5 |
| 15.6, 4 | 16,736 | 559 | 16,979 | 1,074 | 36.0 s, then 21.8 |

The times are from an ARM machine that is itself emulated: they compare with each other and say nothing about a Mac. The file has 9 to 14 MB.

**What it isn't:** a stored state of a VM. The file holds translated code and copies of the bytes it came from, and a start with it goes through every step of a start without.

**Open:** blocks that run over the end of a page (most of the rest), code of a single program (only the kernel's and what processes share is kept), and what it saves on a real Mac.
