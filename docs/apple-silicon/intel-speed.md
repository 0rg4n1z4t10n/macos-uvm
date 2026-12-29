# Intel macOS on Apple silicon, as fast as native: the budget

Pedro's goal of 29 December 2026: on par with native Intel and native Apple silicon, by the engine and by what the guest does, with everything able to run inside a real VM. **[M]** measured by us, **[P]** published by others and not measured by us, **[E]** estimate.
How the engine works stands in [intel-guests.md](intel-guests.md).

## First table

All of ours on the same M5 Max: the native and Rosetta columns with the same program, 28 December 2026. The VM had one processor for the small jobs and four for the builds, fixed addresses only where it says so. A new run with the Mac to itself comes next; copying, files and hand-overs weren't fair to the Mac in the first, as its own runs sat in a sandbox.

| Job | Native arm64 [M] | Rosetta [M] | Our VM [M] | Native Intel | Who holds the time |
|---|---|---|---|---|---|
| Whole numbers (SHA-256, 64 bytes) | 149 ns | 230 ns | 221 ns | 2.5 times the arm64 time: 370 ns [E] from [P1, P2] | Engine |
| Floating point | 8.9 ns | 10.6 | 11.2 | 22 [E] | Engine |
| Sorting, a number | 56 ns | 74 | 83 | 137 [E] | Engine |
| Following a list of 16 MB | 27 ns | 32 | 32 | None found | The Mac's memory |
| Jumps that can't be foreseen | 2.2 ns | 7.5 | 8.0 | None found | Engine |
| A system call | 89 ns | 177 | 211 | None found that measures a real one | Engine |
| 4 KB of new memory | 130 ns | 487 | 1,277 | None found | Both: the guest's kernel handles one page at a time, the engine answers each |
| A process that ends at once | 0.43 ms | 1.91 | 1.65 | 0.13 to 0.15 [P3, P4], smaller programs than ours | Both |
| Starting a program | 0.98 ms | 6.0 | 12.6, **5.2 with fixed addresses** | None that we trust | Both: 40 libraries one by one in a recovery without a cache |
| 24 C files and 3 links, one at a time | 1.12 s | 2.49 | 9.8, **5.5 with fixed addresses** | 2.9 s [E] from [P1, P2] | Engine, then the guest |
| The same, four at a time | 0.33 s | 0.71 | 7.0, **3.8 with fixed addresses** | 0.85 s [E] | Engine |
| Full 10.15.7, start to a shell in Terminal | Doesn't exist | Doesn't exist | 7.9 s, 6.2 with eight processors | None found for a VM | Both, being taken apart |

**What "native Intel" means here.** For compiling, the last iMac with ten cores does 9.40 thousand lines a second in Geekbench 6 with one core and 90.1 with all [P1], an M5 Max 24.2 and 272.4 [P2]. Over all single-core jobs it is 1,749 against 4,295. So the last Intel Macs have about two fifths of this Mac's speed, and Rosetta on it is already faster than they were.
**For computing our VM is past native Intel today. For everything that starts programs it isn't.**

- P1: [iMac20,2, Core i9-10910, macOS 26](https://browser.geekbench.com/v6/cpu/15380228)
- P2: [Mac17,6, M5 Max with 18 cores, macOS 26.4](https://browser.geekbench.com/v6/cpu/17362549)
- P3: OSBench on a [MacBook Pro with a Core i7-6700HQ, macOS 11.2](https://openbenchmarking.org/result/2102108-HA-2102101HA85): 129 µs for a process. It also gives 47 µs for starting a program, which we don't believe for macOS
- P4: [a student's measurements](https://tahara26.github.io/CSE%20221%20System%20Measurement%20Project.pdf) on a MacBook Pro with a Core i7-7660U, macOS 11.1: 150 µs in the middle

## Causes, and what can be reached

| Gap | Cause, and how we know | Side | What we do | Goal [E] | Can Rosetta do it, or its technique | Leaves the VM |
|---|---|---|---|---|---|---|
| Builds | **The table that says where a program's translations are was too short** [counted]: 24,576 entries, and a clang enters more. It ran full 3,828 times in three builds, was emptied each time, and 2.7 million pages of code were looked up again through the host, 4.2 µs each with the wait for the one lock. That is 5 of 16 s of one processor | Engine | Tables grow to 196,608 entries. On Linux 40,000 functions in 9 processes: 794 emptyings before, none after. Built, goes to the M5 next | 3.0 s one at a time, 1.5 s four at a time | Technique: Rosetta maps a file translated ahead, so there's nothing to look up | No |
| Builds, after that | Each process still asks the host once for each page of code, about 2,500 for a clang | Engine | Answer from inside the VM, from a table that all processes share | 2.6 and 1.0 s | Same | No |
| New memory | One fault of the guest for each 4 KB, 1.1 µs. Rosetta's programs get 16 KB at a time | Both | First what a fault's 1.1 µs are made of | 700 ns | No: Rosetta's programs use the Mac's own memory | No |
| Starting a program | 40 libraries loaded one by one, at addresses drawn anew | Guest, then engine | A library cache made once (10.8.5: from 3.5 to 2.5 s to a shell, 10.10.5: from 8.8 to 5.5 [M]); code that fits any address | 2 ms | Technique: translate the cache once | No |
| Processes | Page tables copied, and copies of pages made at the first store | Both | After builds | 1.0 ms | No | No |
| System calls | 211 ns, Rosetta 177 | Engine | Little left | 180 ns | No | No |
| Jumps, sorting | Within 12 % of Rosetta | Engine | Compare single loops | As Rosetta | Technique | No |

Nothing in this list needs guest code to run outside the VM.
