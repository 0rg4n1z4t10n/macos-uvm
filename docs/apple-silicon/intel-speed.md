# Intel macOS on Apple silicon, as fast as native: the budget

Pedro's goal of 29 December 2026: on par with native Intel and native Apple silicon, by the engine and by what the guest does, with everything able to run inside a real VM. **[M]** measured by us, **[P]** published by others and not measured by us, **[E]** estimate.
How the engine works stands in [intel-guests.md](intel-guests.md).

## First table

All of ours on the same M5 Max with nothing else of ours running, 29 December 2026: the native and Rosetta columns with the same program, best of five. The VM had one processor for the small jobs and four for the builds, fixed addresses only where it says so. The day before, the build took 5.5 and 3.8 s with fixed addresses.

| Job | Native arm64 [M] | Rosetta [M] | Our VM [M] | VM against Rosetta | Native Intel | Who holds the time |
|---|---|---|---|---|---|---|
| Whole numbers (SHA-256, 64 bytes) | 147 ns | 231 ns | 223 ns | 0.97 | 2.5 times the arm64 time: 370 ns [E] from [P1, P2] | Engine |
| Floating point | 8.9 ns | 10.6 | 11.2 | 1.05 | 22 [E] | Engine |
| Sorting, a number | 56 ns | 80 | 85 | 1.07 | 137 [E] | Engine |
| Following a list of 16 MB | 48 ns | 53 | 48 | 0.90 | None found | The Mac's memory |
| Filling and copying 1 MB | 23 µs | 43 | 32 | 0.74 | None found | The Mac's memory |
| Jumps that can't be foreseen | 2.3 ns | 6.7 | 7.2 | 1.10 | None found | Engine |
| A system call | 87 ns | 184 | 218 | 1.18 | None found that measures a real one | Engine |
| 4 KB of new memory | 148 ns | 496 | 1,132 | 2.28 | None found | Both: the guest's kernel handles one page at a time, the engine answers each |
| Finding, opening and reading a file | 7.5 µs | 7.3 | 3.7 | 0.50 | None found | The guest's kernel does it without the Mac's checks: another system, not a faster engine |
| Handing over between two threads | 4.1 µs | 5.6 | 2.8 | 0.50 | None found | One processor in the guest, several on the Mac: not a like for like |
| A process that ends at once | 0.48 ms | 2.10 | 1.13 | 0.54 | 0.13 to 0.15 [P3, P4], smaller programs than ours | Both |
| Starting a program | 1.13 ms | 7.3 | 12.5, **3.8 with fixed addresses** | 1.76, **0.54** | None that we trust | Both: 40 libraries one by one in a recovery without a cache |
| 24 C files and 3 links, one at a time | 1.28 s | 2.98 | 6.9; **4.5 with addresses drawn once for each start of the VM, or fixed** | 2.3, **1.5** | 2.9 s [E] from [P1, P2] | Engine, then the guest |
| The same, four at a time | 0.36 s | 0.80 | 4.3; **1.4 the same way** | 5.4, **1.8** | 0.85 s [E] | Engine |
| Full 10.15.7, start to a shell in Terminal | Doesn't exist | Doesn't exist | 7.9 s, 6.2 with eight processors | | None found for a VM | Both, being taken apart |

**What "native Intel" means here.** For compiling, the last iMac with ten cores does 9.40 thousand lines a second in Geekbench 6 with one core and 90.1 with all [P1], an M5 Max 24.2 and 272.4 [P2]. Over all single-core jobs it is 1,749 against 4,295. So the last Intel Macs have about two fifths of this Mac's speed, and Rosetta on it is already faster than they were.
**For computing our VM is past native Intel today. For everything that starts programs it isn't.**

- P1: [iMac20,2, Core i9-10910, macOS 26](https://browser.geekbench.com/v6/cpu/15380228)
- P2: [Mac17,6, M5 Max with 18 cores, macOS 26.4](https://browser.geekbench.com/v6/cpu/17362549)
- P3: OSBench on a [MacBook Pro with a Core i7-6700HQ, macOS 11.2](https://openbenchmarking.org/result/2102108-HA-2102101HA85): 129 µs for a process. It also gives 47 µs for starting a program, which we don't believe for macOS
- P4: [a student's measurements](https://tahara26.github.io/CSE%20221%20System%20Measurement%20Project.pdf) on a MacBook Pro with a Core i7-7660U, macOS 11.1: 150 µs in the middle

## The target: within 125 ms

Pedro's target of 29 December 2026, 07:07 UTC: "Your goal should with within 125ms of Rosetta/Native if feasible". Read as: each job within 125 ms of Rosetta's time, then of native's.

| Job | Native [M] | Rosetta [M] | Our VM [M] | To Rosetta | To native |
|---|---|---|---|---|---|
| 24 C files and 3 links, one at a time | 1,200 ms | 2,740 | 3,670 | **930 ms** | 2,470 |
| The same, four at a time | 340 ms | 750 | 1,240 | **490 ms** | 900 |
| Starting a program | 1.0 ms | 6.3 | 6.8 to 6.9 | 0.6 ms | 5.9 ms |
| Every other job of the first table | | | | Under 1 ms | Under 1 ms |

Programs lie at addresses drawn once for each start of the VM, or fixed. So the target is met everywhere but in the builds, and there it is a matter of what the engine does beside running code.

All three columns are from one round with the Mac to itself, 29 December, 07:45 UTC; our VM's from its second start, with what the first one kept.

**Where the 3.67 s of the build with one file at a time go** [M, a thousand samples a second; processors that wait for work are left out]:

| Part | ms | What it is | Can it go? |
|---|---|---|---|
| Programs' code | 1,860 | The compiler itself, translated. A quarter of it is waiting for instructions that aren't in the processor's cache | Rosetta has this part too. Ours has 2.6 words for each of Intel's instructions; how many Rosetta has we haven't counted |
| The guest kernel's code | 365 | Page faults, processes made and ended | In part, by fewer faults. Rosetta's programs have the Mac's own kernel for this |
| Looking up where a jump leads | 405 | A call from one page of code to another goes through a table, as another address space may have another page there | **Most of it, next**: a tag by page is compared and the call goes straight on. Right on Linux |
| The monitor inside the VM | 630 | For three builds: 190,000 questions for shared code at 1.5 µs, 290,000 returns from page faults at 0.9, a million stores to page tables at 0.3, 180,000 page faults, 130,000 calls of the interrupt controller | Half of it |
| Outside the VM, new translations | 185 | 98,000 at 3.7 µs in three builds | Most of it: they are the ones that a start still makes anew |
| Outside the VM, code let go | 185 | 158,000 pages, as processes end | Most of it: an address space that ends can be forgotten as a whole |

So 1.4 s are the engine's own work, and 0.93 s are missing to Rosetta: the target needs six tenths of that work gone. The way to native's 1.2 s is another matter: there the compiler's own code would have to run as fast as code made for this processor, and Rosetta doesn't reach that either.

**Done that morning, together 0.3 s:** a program goes on in the middle of its code after a page fault (400,000 times in three builds), the first question for a page brings all that is known of it (190,000 questions left of 600,000), and a page table that is being taken down is let go after eight entries.

## Causes, and what can be reached

| Gap | Cause, and how we know | Side | What we do | Goal [E] | Can Rosetta do it, or its technique | Leaves the VM |
|---|---|---|---|---|---|---|
| Builds | **The table that says where a program's translations are was too short** [counted]: 24,576 entries, and a clang enters more. It ran full 3,828 times in three builds, was emptied each time, and 2.7 million pages of code were looked up again through the host, 4.2 µs each with the wait for the one lock. That is 5 of 16 s of one processor | Engine | Tables grow to 196,608 entries. **Done: none is emptied any more, and four at a time take 1.7 s in place of 3.8 [M]** | 3.0 s one at a time, 1.5 s four at a time | Technique: Rosetta maps a file translated ahead, so there's nothing to look up | No |
| Builds, after that | Each process still asked the host for each block of code that it hadn't run yet: half a million times in three builds, 1.7 of one processor's 11 s [counted]. And a program that runs right after another often gets page tables at the same place, so the engine took the two for one and shared nothing: the build with one at a time gained least | Engine | The monitor inside the VM answers from the table that all share, and a page that outlives a process counts as shared. On Linux nine of ten such ways out of the VM are gone, results right on 1 and 4 processors. **Done: 4.5 s and 1.4 s in place of 5.2 and 1.7 [M]** | 3.5 and 1.2 s | Same | No |
| Builds with random addresses | A compiler that runs at a new address each time was translated each time: 6.9 million blocks in three builds, 17 of one processor's 31 s [counted] | Engine | A translation is copied to the new address, and the places in it that depend on the address are filled in; the first block of a page brings the page's others. **Done: 6.9 and 4.3 s in place of 11.5 and 8.8, 6.4 million copies compared with new translations, none wrong [M].** A copy costs 0.76 µs and all processors wait for one lock, so quicker copying comes next | 6 and 3 s | Technique: Rosetta's files are made once and fit any address | No |
| The same, by the guest | The kernel draws a program's address for each process | Guest | `UVM_VMM_FIXED_ADDRESSES=start`: it draws once for each start of the VM. **Done: in all of 10.15.7 the build takes 4.5 and 1.4 s, as with fixed addresses, in place of 12 and 9 [M, other work beside it].** Off by default: whoever knows where a program lies in one process knows it for the next | 4.0 and 1.2 s | No | No |
| New memory | One fault of the guest for each 4 KB, 1.1 µs. Rosetta's programs get 16 KB at a time; each of the guest's page-table stores waits for one lock, 0.1 µs with one processor and 0.5 with four [counted] | Both | The guest writes its page tables 3.5 times for each page it takes and gives back, and each write stops its processor: that is half of the 1.1 µs [M]. Three quarters of the writes fill an empty entry and no longer take the lock. Next, but later: let the guest write its lowest tables freely and look at them when it says that they changed, as KVM does. In a build that would be 2 to 4 % [E], so translation comes first | 700 ns | No: Rosetta's programs use the Mac's own memory | No |
| Starting a program | 40 libraries loaded one by one, at addresses drawn anew | Guest, then engine | A library cache made once (10.8.5: from 3.5 to 2.5 s to a shell, 10.10.5: from 8.8 to 5.5 [M]); code that fits any address | 2 ms | Technique: translate the cache once | No |
| Processes | Page tables copied, and copies of pages made at the first store | Both | After builds | 1.0 ms | No | No |
| System calls | 211 ns, Rosetta 177 | Engine | Little left | 180 ns | No | No |
| Jumps, sorting | Within 12 % of Rosetta | Engine | Compare single loops | As Rosetta | Technique | No |

**All of 10.15.7 from its start to Terminal, 8.5 s.** Until 29 December each start translated all of its 1.2 million blocks anew [counted], for two reasons that hid each other. The file kept from the start before had grown past the engine's own limit, so it was made each time and never read. And `UVM_VMM_FIXED_ADDRESSES=1` never fixed
the programs' addresses after 10.9: from 10.10 on, the function that we patched is part of the one that calls it. All nine kernels from 10.7.5 to 10.15.7 are read now, and the number is taken out where each draws it. Our builds had fixed addresses by another way, a flag for each new process, so their figures stand.

Nothing in this list needs guest code to run outside the VM.
