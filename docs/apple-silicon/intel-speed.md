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
| 24 C files and 3 links, one at a time, **macOS as it comes**: it draws an address for each program and library | 1,140 ms | 2,517 to 2,576 | 2,579 to 2,589 | **30 to 70 ms, met** | 1,440 |
| The same, four at a time | 328 ms | 705 to 718 | 765 to 781 | **50 to 70 ms, met** | 440 |
| One at a time, fixed addresses | | | 2,455 to 2,496 | **60 to 80 ms ahead** | 1,340 |
| The same, four at a time | | | 708 to 743 | **up to 25 ms, met** | 390 |
| Starting a program | 1.0 ms | 6.3 | 6.8 to 6.9 | 0.6 ms | 5.9 ms |
| Every other job of the first table | | | | Under 1 ms | Under 1 ms |

So the target is met with the settings that a user would keep, and no option that weakens protection is needed for it. The builds' figures are from 29 December, 10:23 UTC, in turns with Rosetta beside them, little other work on the Mac, seven starts with random addresses; native from 08:34, the programs from 07:45. Our VM's come from its second and later starts, with what the first one kept; a very first one takes 2.9 s.

**What macOS's own drawing cost, and what cured it** [counted]: a program lies elsewhere in each process, so its translated code was copied to each new address, a million pieces a second. 5.6 and 3.2 s for the two builds. Now there is one translation for all addresses (`intel-guests/engine/anywhere.h`). Each program and each library has a home, an address that no process uses, and is translated for that. Each process notes how far it has them from home, and code that needs one of their addresses adds it: a load and two additions in place of three moves.

| Step | One at a time | Four |
|---|---|---|
| Copied to each address | 5,650 ms | 3,230 ms |
| One translation, for four things that move in a process | 6,090 and more | 3,400 and more |
| For each of up to 4,096 programs and libraries. A system without a cache of its libraries puts random pages between them, so each one moves on its own: 605,000 of 620,000 pages had found no place among the four | 2,850 | 920 to 1,110 |
| The distances lie before the lookup table and not among its entries, where searches ran through them, 8 % of all samples; and a page of a known program goes home from its first use | 2,580 | 770 |

**Where 3.67 s of the build with one file at a time went at 07:45** [M, a thousand samples a second; processors that wait for work are left out]:

| Part | ms | What it is | Can it go? |
|---|---|---|---|
| Programs' code | 1,860 | The compiler itself, translated. A quarter of it is waiting for instructions that aren't in the processor's cache | Rosetta has this part too. Ours has 2.6 words for each of Intel's instructions; how many Rosetta has we haven't counted |
| The guest kernel's code | 365 | Page faults, processes made and ended | In part, by fewer faults. Rosetta's programs have the Mac's own kernel for this |
| Looking up where a jump leads | 405 | A call from one page of code to another goes through a table, as another address space may have another page there | **Most of it, next**: a tag by page is compared and the call goes straight on. Right on Linux |
| The monitor inside the VM | 630 | For three builds: 190,000 questions for shared code at 1.5 µs, 290,000 returns from page faults at 0.9, a million stores to page tables at 0.3, 180,000 page faults, 130,000 calls of the interrupt controller | Half of it |
| Outside the VM, new translations | 185 | 98,000 at 3.7 µs in three builds | Most of it: they are the ones that a start still makes anew |
| Outside the VM, code let go | 185 | 158,000 pages, as processes end | Most of it: an address space that ends can be forgotten as a whole |

So 1.4 s were the engine's own work, and 0.93 s were missing to Rosetta: the target needed six tenths of that work gone. The way to native's 1.2 s is another matter: there the compiler's own code would have to run as fast as code made for this processor, and Rosetta doesn't reach that either.

**Done that morning, together 0.3 s:** a program goes on in the middle of its code after a page fault (400,000 times in three builds), the first question for a page brings all that is known of it (190,000 questions left of 600,000), and a page table that is being taken down is let go after eight entries.

**Where 2.98 s go an hour later** [M]: the compiler 1,670 ms, the guest's kernel 240, jumps looked up 140, ways into the monitor and out 130, page tables 150, the host 240, the rest of the monitor 340, nobody at work 60. What did it: code that begins in the last bytes of a page, and libraries that lie at more than four addresses, were still private to each process, 360,000 of the 380,000 pieces that three builds translated anew. Both are shared now. Jumps to another page compare a tag; that alone gained nothing, as long as a third of the code was made anew for each process and its ways with it.

**Then the compiler's own code, 0.4 s more.** The same piece of Intel code (LLVM's library, 2 MB of it, all paths from its functions) took 1.57 million ARM words and takes 0.62 million now [counted on Linux]:

| Cut | Words left |
|---|---|
| Before | 1.57 million |
| Flags are kept only where something reads them. They were exact at each instruction that could fault, for the frame of a page fault, which nobody reads them from but a debugger | 1.27 |
| A jump to a later place in the same block goes there. It got a block of its own, with a copy of all that follows | 1.06 |
| A block ends where another one begins, in place of copying it | 0.75 |
| Pushes and pops in a row have one form. They had two, one for the usual case that they stay in one page | 0.65 |
| The auxiliary carry isn't kept for code that isn't looked at. In 64-bit code only `lahf` and `pushf` show it | 0.62 |

The last one and the first are the only ones that a program could see, and none that a compiler made looks there; `UVM_VMM_ENGINE_DENSE=0` gives the exact form back. 2,500 functions of random instructions give what an Intel processor gives, in both forms.

## What is left to native's time

Native compiles the 24 files one at a time in 1.14 s, our VM in 2.5 [M]. Where those 2.5 s go, from samples of 29 December, 10:23 UTC:

| Part | ms | What could be had |
|---|---|---|
| The compiler's translated code | 1,165 | As much as native takes for all of it, with a compiler made for this processor. 23 % of these samples stand on the first word of a block, so the processor waits for code to come from memory; that is some 270 ms, and the code's order in memory is being tried |
| The guest's kernel | 275 | Native has its own kernel's work too |
| Translating in the host | 185 | Nearly all: with a home for each program kept between starts, a second start translates next to nothing on Linux |
| Nobody at work | 150 | Unknown; part of it is `make` and the disk |
| Ways between blocks (searching, first calls) | 111 | Half |
| The rest of the monitor: page faults, page tables, interrupts, clock | 480 | A third to a half |

So native's time plus 125 ms can't be reached for a build: the compiler's own instructions, translated, already take as long as native's whole build, and Rosetta, which does nothing but translate, needs 2.5 s. What can be reached is to be some 0.4 s faster than Rosetta [E]. For everything that doesn't start programs or take new memory the gap to native is under 1 ms already.

**Counted in three builds** [one processor]: 264,639 page faults, 1,019,316 stores to page tables that stop the program for 0.18 µs each, 275,667 returns from events at 0.76, 288,895 entries filled in our own tables at 0.19, 110,930 searches at 0.49. Two ideas were weighed and left:

- **Letting the guest write its page tables freely**, and looking at them when it says that they changed. An x86 processor may take a new entry without being told, so an entry that was empty needs no word from the guest. We'd have to look at a whole table at each fault. Three quarters of the stores fill empty entries, 0.18 µs each; gain 60 ms a build at most, for a new way to be wrong.
- **Bringing the neighbours of a page with it**, by a change in the guest's kernel. It saves the way in and out, not the work on each page, and pages that nobody wanted cost as much as the others. Under 100 ms [E].

**What Rootstock says to this** ([its measurements](https://github.com/steelbrain/rootstock/blob/main/docs/measurements.md), read on 29 December). It goes the other way, ARM systems on x86 processors, but is built much like ours, and its author has written down what gained nothing. All its figures are from x86 hosts.

| Its finding | For us |
|---|---|
| Where translated code lies in memory is worth 0.6 to 1.6 % in whole programs. How much of it there is counts more: 10 % more lines of hot code cost 1 % | Fits ours: code in the program's own order gained nothing in a build. That idea is closed; shorter code stays open |
| A second, better translation of hot code was slower in 12 of 12 pairs, and is off | Not to be started here |
| Joining callees with callers: 6 to 8 % in two programs, nothing in two. Leaving out code that never ran: -6 to +7 % | Not next |
| macOS itself runs long straight code that comes round a few times; a tenth of the programs' time is in small loops. So the ways into and out of a piece of code weigh most | Fits the flat picture of our starts |
| **A check in front of each jump to another page costs 2 to 4 %. One check for all pages under one last page table, some 2 MB in Intel's tables, costs 0 to 0.8 %**, as jumps inside such a stretch then go straight | **The one new idea for us.** Our jumps to another page compare a tag for each page, and looking up jumps takes 10 to 11 % of the processors' time in the start of all of 10.15.7 |

**Counted then, in the start of all of 10.15.7** [M, about 20,000 samples of busy processors]: 8 to 9 % of them are in the lookup of jumps. Seven of ten lookups go from a shared library to a shared library and two of ten from the kernel to the kernel, where links hold already and no check is needed; only 7 % start in a program. So Rootstock's stretches would save us little. But four of five lookups go where the same place went before: a library's stub always leads to one function.

**So each such place remembered its first target, and that is out again** (tried in 3b2b863e, 29 December). It compared the pointer with the target it knew and jumped, or else searched. It ran nothing ahead of time, and gave 0 wrong results on Linux. It also gained nothing [M, M5 Max, load 5 to 7, the same core with and without it]:

| | With | Without |
|---|---|---|
| All of 10.15.7, Terminal's window, starts 3, 4 and `fast8` | 7.1, 5.7, 5.8 s | 6.6, 5.4, 5.6 s |
| Three builds in turns, the second and third in each | 820 to 864 ms | 819 to 856 ms |

Why a tenth of the samples didn't turn into time isn't known. Pedro doesn't want an engine that runs code on a guess, and this was a step that way for nothing. **The rule since then:** nothing runs before it's known to be needed, nothing is rolled back, no paths are built from counts of what ran, and a change that shows no gain goes.

**What four older parts are worth by themselves** [M, 29 December, 18:48 to 19:07 UTC, quiet Mac, two rounds in turns; full 10.15.7 one round]. Each compares or links before use, none runs anything ahead:

| Switched off | Build, one file at a time | Four at a time | Full 10.15.7, start 4 | |
|---|---|---|---|---|
| Nothing | 2.92 and 2.95 s | 0.77 to 0.82 s | 5.4 s | |
| Return addresses kept beside the guest's stack and compared (the original engine's) | 3.91 and 3.95 | 0.97 to 1.00 | 7.6 | Worth 1.0 s. Stays |
| Tags for jumps to another page (`TAGS`) | 3.17 and 3.22 | 0.84 to 0.86 | 5.5 | Worth 0.25 s of a build. Stays |
| Ways joined before their first use (`JOINS`): each way out of a block stood in a list, and was linked as soon as its target was there, not at the first jump | 2.93 and 2.98 | 0.78 to 0.82 | 5.2 | Nothing that shows. Out |
| A page's pieces in the program's order (`ORDER`), not in the order of their first use | 2.95 and 2.99 | 0.77 to 0.80 | 5.5 | Nothing that shows. Out |

Rosetta on the same Mac in the same half hour: 2.50 to 2.73 s and 0.70. With both out, in turns with the engine before it and with other work on the Mac: 3.17 and 3.21 s against 3.12 and 3.17 one at a time, 0.85 to 0.93 against 0.87 to 0.88 four at a time, and 5.3 s for the full 10.15.7.

**Five cuts from the samples of one start of all of 10.15.7** (29 December, evening). Where each processor was, a thousand times a second, read stretch by stretch:

| What the samples showed | The cut |
|---|---|
| 0 to 0.04 s: the VMM reads the translations of the last start, 32 ms | Several threads read the file |
| 0.14 to 0.20 s: one processor in `sdt_early_init`. The kernel looks for DTrace's static probes among its symbols, and goes through all symbols again for each | `UVM_VMM_DTRACE=0`: it returns at once. DTrace's provider `sdt` has no probes then |
| All along: 4 % of the translated code that runs is the kernel's hash, for each page of signed code at its first use | `UVM_VMM_PAGE_CHECKS=0`: the page counts as good. A program changed on the disk runs then, so it's an option (`docs/boot-decisions.md`, S13) |
| 2.45 to 2.9 s: the automatic log-in checks the password twice, 0.1 s each, on one processor. The system set 67,567 rounds when it made the user | The user's record gets 1,000 rounds. The password lies readable in `/etc/kcpassword` for such a log-in anyway |
| 3.25 to 5 s: 7.7 % of all processors' time is waiting for the monitor's one lock. Two of three million stores that take it set or clear a bit in a page table that only macOS reads | Such stores, and those that fill an empty entry, are done without the lock (`marks.h`) |

And blocks that come back from the last start are shown to the other processors page by page, not one by one: each had its own pass over the instruction caches and a word to every processor.

What they bring [M, M5 Max with other work, load 5 to 14, three rounds in turns]:

| | Before | With the engine's cuts | With the kernel's two as well |
|---|---|---|---|
| All of 10.15.7, Terminal's window, start 4 | 6.0, 6.8, 6.3 s | 6.5, 7.0, 6.7 | **5.4, 5.3, 5.7** |
| 10.15.7 Recovery, shell in Terminal, starts 4 to 6 | 1.93, 1.99, 1.88 | 1.93, 1.82, 1.87 | **1.84, 1.76, 1.84** |
| Build, one file at a time | 3.04, 3.05 | 2.95, 2.99 | |
| Four at a time | 0.83, 0.82 | **0.77, 0.77** | |

Rosetta in the same minutes: 2.56 to 2.64 s and 0.71 to 0.73. So the lock counts where processors work side by side, and in the full system the kernel's own two weigh most.

## Causes, and what can be reached

| Gap | Cause, and how we know | Side | What we do | Goal [E] | Can Rosetta do it, or its technique | Leaves the VM |
|---|---|---|---|---|---|---|
| Builds | **The table that says where a program's translations are was too short** [counted]: 24,576 entries, and a clang enters more. It ran full 3,828 times in three builds, was emptied each time, and 2.7 million pages of code were looked up again through the host, 4.2 µs each with the wait for the one lock. That is 5 of 16 s of one processor | Engine | Tables grow to 196,608 entries. **Done: none is emptied any more, and four at a time take 1.7 s in place of 3.8 [M]** | 3.0 s one at a time, 1.5 s four at a time | Technique: Rosetta maps a file translated ahead, so there's nothing to look up | No |
| Builds, after that | Each process still asked the host for each block of code that it hadn't run yet: half a million times in three builds, 1.7 of one processor's 11 s [counted]. And a program that runs right after another often gets page tables at the same place, so the engine took the two for one and shared nothing: the build with one at a time gained least | Engine | The monitor inside the VM answers from the table that all share, and a page that outlives a process counts as shared. On Linux nine of ten such ways out of the VM are gone, results right on 1 and 4 processors. **Done: 4.5 s and 1.4 s in place of 5.2 and 1.7 [M]** | 3.5 and 1.2 s | Same | No |
| Builds with random addresses | A compiler that runs at a new address each time was translated each time: 6.9 million blocks in three builds, 17 of one processor's 31 s [counted] | Engine | A translation is copied to the new address, and the places in it that depend on the address are filled in; the first block of a page brings the page's others. **Done: 6.9 and 4.3 s in place of 11.5 and 8.8, 6.4 million copies compared with new translations, none wrong [M].** **Then one translation for all addresses: 2.58 and 0.77 s [M]**, see above | 2.5 and 0.7 s | Technique: Rosetta's files are made once and fit any address | No |
| The same, by the guest | The kernel draws a program's address for each process | Guest | `UVM_VMM_FIXED_ADDRESSES=start`: it draws once for each start of the VM. **Done: in all of 10.15.7 the build takes 4.5 and 1.4 s, as with fixed addresses, in place of 12 and 9 [M, other work beside it].** Off by default: whoever knows where a program lies in one process knows it for the next | 4.0 and 1.2 s | No | No |
| New memory | One fault of the guest for each 4 KB, 1.1 µs. Rosetta's programs get 16 KB at a time; each of the guest's page-table stores waits for one lock, 0.1 µs with one processor and 0.5 with four [counted] | Both | The guest writes its page tables 3.5 times for each page it takes and gives back, and each write stops its processor: that is half of the 1.1 µs [M]. Three quarters of the writes fill an empty entry and no longer take the lock. Next, but later: let the guest write its lowest tables freely and look at them when it says that they changed, as KVM does. In a build that would be 2 to 4 % [E], so translation comes first | 700 ns | No: Rosetta's programs use the Mac's own memory | No |
| Starting a program | 40 libraries loaded one by one, at addresses drawn anew | Guest, then engine | A library cache made once (10.8.5: from 3.5 to 2.5 s to a shell, 10.10.5: from 8.8 to 5.5 [M]); code that fits any address | 2 ms | Technique: translate the cache once | No |
| Processes | Page tables copied, and copies of pages made at the first store | Both | After builds | 1.0 ms | No | No |
| System calls | 211 ns, Rosetta 177 | Engine | Little left | 180 ns | No | No |
| Jumps, sorting | Within 12 % of Rosetta | Engine | Compare single loops | As Rosetta | Technique | No |

**All of 10.15.7 from its start to Terminal, 8.5 s.** Until 29 December each start translated all of its 1.2 million blocks anew [counted], for two reasons that hid each other. The file kept from the start before had grown past the engine's own limit, so it was made each time and never read. And `UVM_VMM_FIXED_ADDRESSES=1` never fixed
the programs' addresses after 10.9: from 10.10 on, the function that we patched is part of the one that calls it. All nine kernels from 10.7.5 to 10.15.7 are read now, and the number is taken out where each draws it. Our builds had fixed addresses by another way, a flag for each new process, so their figures stand.

Nothing in this list needs guest code to run outside the VM.
