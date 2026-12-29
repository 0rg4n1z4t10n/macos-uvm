# Where Rosetta can help an Intel guest

27 December 2026. A review from sources only: nothing here has run on a Mac yet. **[S]** stands in the named source. **[E]** is our estimate or conclusion.
The design that follows from it is in [intel-guests.md](intel-guests.md).

**Result [E].** Rosetta can't run an Intel macOS kernel, and letting it run only the programs of an Intel guest would cost more than it gains.
What the programs gain from Rosetta, the open engine Hybrid Hypervisor already reaches for most single instructions on the same chip. Its gap lies elsewhere: starting programs, page faults and translating
everything again at each start. Rosetta has no answer to the first two inside a guest, and we can build the third ourselves.

So: Rosetta's processor bits, Rosetta as the yardstick and the referee of our tests, and Rosetta inside an arm64 guest for those who need Intel programs and not an old system.
One private piece of Virtualization is worth a look on the Mac before we settle (option 5).

## How fast Rosetta is, and how far the engine is

| | Rosetta | Hybrid Hypervisor, whole guest | Gap | What the engine should reach |
|---|---|---|---|---|
| Mixed computing, one core | 78 % of native (M1, Geekbench 5: 1,313 of 1,687) [S1] | About 43 % (M4, Geekbench 5 in Mojave: 1,128 [S2]; native M4s: 2,539 to 2,678 [S3]) | Nearly half as fast as Rosetta | 70 % of native |
| Single instructions (M4 Max) [S4] | function with a frame 1.75 ns; `sqrtsd` 0.49; `fxsave` 8.2; 16-byte `rep movsb` 4.73 | 1.54; 0.49; 7.7; 4.93 | None for these | Keep |
| Loops over vectors (M4 Max) [S4] | 0.063, 0.009, 0.083 ns an item | 0.127, 0.012, 0.156 | 1.3 to 2 times slower | As Rosetta |
| Compiling | 50 % of native (gcc in SPEC 2017, M1) [S5] | SQLite in 25.6 s on an M4 Max, against 227 s in QEMU [S6]. No native figure | Not known | 40 % of native |
| Starting programs | One large program: 6.4 s at its first start, with 56 ms up to its last import later [S7] | 16 ms for the smallest program, in a Linux guest [S6] | Probably the largest | Under 3 ms |
| System calls | No figure found | About 60 ns for each trip to the engine's monitor, 875 ns for one out of the VM [S4] | Not known | Under 300 ns |
| Page faults | 44 µs for a write fault; as we read it, one that the program handles itself [S7] | No figure found | Not known | Under 2 µs |
| AES-GCM | No figure found | 21 MB/s, slower than QEMU's 61 [S6] | Large | 1 GB/s |

The Geekbench rows compare different chips and are only a guide. [S2] and [S6] are from mid-November; [S4] shows many gains of 8 and 9 December that they don't have.
The goals in the last column are ours. [`vmm/cross/bench.c`](../../vmm/cross/bench.c) has small jobs for all of this. On Pedro's Mac it will run native, under Rosetta and in our guest.

## The pieces

| Piece | What it is | Of use to us |
|---|---|---|
| `runtime`, `libRosettaRuntime` | Loaded by the kernel into each Intel process, just below the Intel shared libraries. Translates what isn't translated yet, and stands between program and kernel [S8, S9] | Options 1 to 3 |
| `oahd`, `oahd-helper`, `translate_tool` | Translate whole files ahead of time into `/var/db/oah`, which SIP guards [S8] | Option 4 |
| `aot_shared_cache` | The system's Intel libraries, translated by Apple, one per macOS release [S10] | Only for that release's libraries. Nothing found that makes one for another release |
| Rosetta for Linux, `rosettad` | The same for Linux programs, with a command that translates a file to a file. Checks that it runs in a VM of Virtualization's [S11, S12] | Options 3 and 4 |
| The kernel's part | In Apple's public source: starts the runtime, hands it the files, gives the process 4 KB pages, keeps register x18, reads its registers for backtraces [S9] | Shows how much the runtime expects of its kernel |
| Processor bits | `ACTLR_EL1`: `EnTSO` 1, `EnAPFLG` 4, `EnAFP` 5, `EnPRSV` 6. The names are in Apple's public source [S9]; their effect was measured by Aurora Linux [S13] | Option 6 |
| `_VZCustomCPUEmulatorConfiguration` | A private class of Virtualization with a file, a memory size and options, and `_setCPUEmulator:` on the VM's configuration [S14] | Option 5 |

## The options

**1. The guest's programs in Rosetta's runtime, in our VM, under the guest's own Intel kernel. No.**

- *What it would do:* programs run as Rosetta runs them; the engine runs only the kernel.
- *Why it's hard:* the runtime makes its own calls to a current arm64 kernel, talks to `oahd` and puts its code and tables into the program's address space. A guest kernel from 2013 knows nothing of these.
  We would have to answer them, hide that memory, and turn a stop in the middle of translated code into exact Intel registers at each interrupt. The runtime only does that for itself.
- *Gain [E]:* small. The engine uses the same way to translate, down to the same registers, and matches Rosetta on most single instructions. Apple's translated libraries don't fit an older guest.
- *Limits:* no 32-bit programs, so not all of Mavericks. Tied to each version of the runtime. Ends with macOS 27.
- *Unknown:* whether the runtime starts at all under another kernel. Our own arm64 guest shows how sensitive it is: there the VM restarts at the runtime's first step ([rosetta.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon/rosetta.md)).
- *Smallest experiment:* that arm64 guest, once it runs a program: list every call the runtime makes before `main`. It costs nothing extra, so we look at the list when it's there.

**2. The guest's programs in an Intel process on the Mac, beside the VM. No, but one cheap measurement could change that.**

- *What it would do:* a process of ours runs under the Mac's Rosetta, maps the guest's memory and jumps into the guest's code. The kernel stays in the VM.
- *Why not [E]:* each system call and page fault becomes a change between process and VM, with a wake-up on the other side: 5 to 50 µs in place of well under 1. A start makes hundreds of thousands of them.
  The code comes from memory and not from files, so Rosetta translates it anew in each process and its best part, the kept translation, falls away. The guest's libraries would also need the addresses that the Mac's use.
- *Smallest experiment:* 100 lines, an ordinary Intel program: map code at a wanted address, run it, time a stop and the way back. Under 5 µs would bring this option back. **Measured on 27 December 2026, M5 Max: 15.7 to 24 µs. The option is out.**
- *Needs:* no entitlement and no setting. Ends with macOS 27.

**3. Rosetta for Linux in our own VM. Not tried: it means getting round a check.**

Outside Virtualization it asks the VM for a fixed text from Apple and stops without it [S11]. Answering in Virtualization's place is getting round that check, so this is for Pedro to decide.
We advise against it: it has the same faults as option 1 and only knows Linux programs. A Linux VM under Virtualization, where it's allowed, brings us no closer to a macOS kernel.

**4. Rosetta translates the guest's files ahead of time, and the engine uses the result. No.**

- *Why it looks good:* the registers are the same in both (`rax` in x0 to `r15` in x15, `xmm0` in v0 and so on) [S4, S8].
- *Why not [E]:* the rest differs: the helper registers, how flags are kept, how calls find their target. The files call into Rosetta's own runtime, so we would need a copy of its behaviour, from a format that Apple doesn't describe and changes.
  They hold no kernel. Whether the Mac's tool takes libraries of another release is unknown.
- *Gain [E]:* the same as translations that our own engine keeps, which works for the kernel too and outlives Rosetta.
- *Smallest experiment, only if our own way fails:* give `translate_tool` one library from Mavericks and see whether it takes it.

**5. Virtualization's private processor emulator. Look first.**

- *What it might be [E]:* a way for Apple to run a VM on another processor's instructions: a program file that gets its own memory inside the VM. That is how Hybrid Hypervisor is built too. We found no description and nobody who used it.
- *Unknown:* everything else: whether macOS ships such a file, for which processor, and what the class expects of it.
- **Looked at on the same day: [cpu-emulator.md](cpu-emulator.md).** It loads a program into the VM, as we would do ourselves, and needs a private right.
- *Smallest experiment:* on Pedro's Mac, reading only: list the class's methods, and search the names of system files for an emulator that goes with it. No disassembling, nothing started. A few minutes.
- *Needs to use it:* most likely `com.apple.private.virtualization`, so SIP and AMFI weakened on the Mac. That makes it something to learn from and not a base for the product, unless it turns out to need no entitlement.

**6. The processor's own help. Yes.**

| Bit | What it does | State | Gain |
|---|---|---|---|
| `EnTSO` | Intel's memory order | Works in our VM: 0 of 2,000,000 rounds out of order, 35,045 without | 41 to 85 % in another translator, FEX [S15]. The engine already uses it |
| `EnAPFLG` | Two of Intel's flags come for free with each addition and comparison | **Refused to a VM on an M5 Max with macOS 26.7.2 (measured).** The flags are lost at each exception unless a second register, `ASPSR_EL1`, is saved, and a hypervisor may block that one [S13] | 6 to 9 % in larger jobs with FEX [S15]. Less for us [E], since the engine only computes these flags when something asks |
| `EnAFP`, `EnPRSV` | Intel's rules for floating point. Refused to a VM as well | M3 and newer have the same in Arm's own form, which the engine uses. Only M1 and M2 would gain | None on an M5 |

*Smallest experiment:* a VM of 20 instructions: set each bit, read it back, compare two numbers, read the flags, take an exception, read them again. One minute, with the entitlement that we already have.

**7. An arm64 macOS guest with Rosetta inside. Yes, for Intel programs.**

It's the fastest way for anyone who needs a 64-bit Intel program and not an old system, and it follows the rule of one macOS release per VM. The Apple silicon work is on it.
It can't do 32-bit programs, and from macOS 28 on only guests with macOS 27 or older have it.

**8. Rosetta as the referee. Yes.**

The engine's authors compare each instruction's result and speed with Rosetta on the same Mac. We do the same for our changes, and store the results: after macOS 27 the referee is gone.
Their script that prints the code Rosetta makes is another matter. We neither run nor ship it.

**Also looked at.** QEMU for Intel Macs, itself translated by Rosetta: two translators on top of each other. The guest's kernel as an ordinary Intel program under Rosetta: each privileged instruction becomes a signal, and a kernel runs them
all the time. An arm64 kernel under an old Intel system: against the rule not to mix releases.

## Which of Rosetta's ideas the engine still lacks

Ordered by the gain that we expect.

| Idea | In the engine? | What we would add | Expected gain [E] |
|---|---|---|---|
| Keep translations | Yes, since 28 December the kernel's, since 29 December programs' too: a file per base, checked against the guest's bytes at first use | | The largest, for starting the VM and programs |
| Translate ahead | In part: what a first start used is there at the second | Translate the rest of the kernel and its drivers when the base is made. The whole library set wouldn't fit: 500 MB are reserved for shared code | What is still made anew at a second start |
| Share between processes | Yes, kernel and system libraries | Share the file between VMs too, read only | Memory, and the second VM's start |
| Fixed registers | Yes | | |
| Calls and returns stay paired | Yes | | |
| Flags only when needed | Yes, two of them kept as raw values | Perhaps `EnAPFLG` | A few percent at most |
| Little work in the kernel's way | Mostly: system calls, faults, timers and interrupts stay in the VM | Fewer device accesses, since each leaves the VM | Some milliseconds per start |
| Fast vector loops, AES | Partly | Improve upstream's code where our measurements show it | Single programs only |

## What Rosetta uses, and what a VM can have of it

As of 29 December 2026. **[M]** is measured on the M5 Max with macOS 26.7.2. The rows about the kernel come from the Apple silicon work, which got Rosetta itself to run in a macOS 27.3.1 VM on that day; its record is to join the docs there.

| What | On the Mac | In a VM | In our engine | Worth |
|---|---|---|---|---|
| Intel's memory order, `EnTSO` | Per thread | Works, from outside and by the VM itself, 0.8 µs for each access [M] | Used, always on | Without it a wrong order in 1.48 million of 3 million reads [M] |
| PF and AF from the processor, `EnAPFLG` | Per thread | **Not to be had.** Hypervisor.framework refuses the bit, and set from inside it has no effect; the register that saves the two flags is an undefined instruction [M]. Rosetta in a VM works PF out by itself, and AF is silently 0 there [M] | Kept as raw values, a move each, made only where somebody may ask | Little: with the bit Rosetta takes 231 ns for our whole number job and the engine without it 223 [M] |
| Intel's floating point, `EnAFP` and `EnPRSV` | Per thread | Not to be had either | `FPCR.AH`, `NEP` and `FIZ`, Arm's own form, which works in a VM on this Mac [M] | Nothing on an M3 or later [E]; M1 and M2 lack the form and would need slower code |
| Flag instructions, atomics, `crc32` | Yes | Yes | Used | |
| 4 KB pages | The kernel gives them to a translated process | The guest's own tables, any size | Used | |
| A whole program translated ahead | `oahd`, a file for each | Our own | Kept from the last start and found by the bytes, the kernel, the libraries and, since 29 December, the programs too | See [intel-speed.md](intel-speed.md) |
| Translations that fit any address | Its files are mapped where the program lies | Our own | Since 29 December: a copy, with the places filled in that depend on the address | Same |
| Calls and returns in pairs | Yes | Yes | Used | |

**Every way to the three bits that we know of:**

| Way | Result |
|---|---|
| Hypervisor.framework, the VM's `ACTLR_EL1` | Takes `EnTSO`, answers "bad argument" to the others [M] |
| The VM sets them itself | The write is taken, only `EnTSO` stays [M] |
| Other calls of Hypervisor.framework | None among the exported ones that opens Apple's own registers to a VM [M] |
| Virtualization's private processor emulator | Loads a program into the VM; nothing found that sets the bits, and it needs a private right ([cpu-emulator.md](cpu-emulator.md)) |
| Running the engine without a VM, as a process that the kernel treats as translated | The kernel sets them for programs that Rosetta runs, and only for those. It would leave the VM, and pretending to be such a program is a line we don't cross |
| A kernel extension, or a hypervisor of one's own below macOS | Would work [E]. Needs the Mac's security lowered. Not built; Pedro's decision, and by the row above it would bring a few percent at most |

**Handing long stretches to Rosetta itself.** One way there and back between a VM and a process beside it takes 15.7 to 24 µs [M]. On whole numbers, memory and forks the engine is ahead of Rosetta already, and at worst 18 % behind it (system calls, which can't be handed over). The jobs where Rosetta
leads by pure computing are floating point (5 %), sorting (7 %) and jumps that can't be foreseen (10 %). At 7 % a stretch has to last 0.3 ms before 24 µs are earned back. In a build an interrupt comes every 0.8 ms on average, and system calls and page faults
50 times as often [M], so nearly no stretch lasts that long, and the few that do gain 4 % at most [E]. The guest's code would also have to leave the VM for it. So closing those 5 to 10 % in the engine comes first, and the trial waits.

## After macOS 27

Apple keeps Rosetta only for some older games from macOS 28 on [S16]. Options 1 to 4 end there. The engine needs Hypervisor.framework and `EnTSO`, which is a documented setting since macOS 15, and no part of Rosetta.

## Sources

- S1: [MacRumors, 2020](https://www.macrumors.com/2020/11/15/m1-chip-emulating-x86-benchmark/)
- S2: pictures and README of [Virtual Intel Mac](https://github.com/nfzerox/VirtualIntelMacOnAppleSilicon) at commit 08136f6f. Four processors gave 3,761; plain QEMU 149 and 563
- S3: Geekbench Browser, Mac mini with M4: [1](https://browser.geekbench.com/v5/cpu/23620859), [2](https://browser.geekbench.com/v5/cpu/23583274), [3](https://browser.geekbench.com/v5/cpu/23678142)
- S4: Hybrid Hypervisor's commit messages, 8 and 9 December 2026, same repository (c4b1f627, abff772f, 17df99c3, 706b71f2, 6fb23649, fe4e334a)
- S5: AnandTech's M1 review of 2020. The original page is gone; we read it in a copy
- S6: [lima-hybrid-hypervisor](https://github.com/lima-vm/lima-hybrid-hypervisor), M4 Max, engine of 17 November
- S7: [measurements in a pull request of AnyPS5](https://github.com/RINNECODER/AnyPS5/pull/392), Mac not named
- S8: Project Champollion, Koh M. Nakagawa, FFRI: [part 1](https://ffri.github.io/ProjectChampollion/part1/); `translate_tool` from our own list of Rosetta's files
- S9: [XNU 12377.1.9](https://github.com/apple-oss-distributions/xnu): `bsd/kern/mach_loader.c`, `osfmk/arm64/proc_reg.h`, `pcb.c`, `osfmk/kern/cambria_layout.h`
- S10: Project Champollion, [part 2](https://ffri.github.io/ProjectChampollion/part2/)
- S11: [Quick look at Rosetta on Linux](https://threedots.ovh/blog/2022/06/quick-look-at-rosetta-on-linux/)
- S12: [Notes on rosettad](https://gist.github.com/arianvp/23bfd2a360116ac80c39f553cae56b3a), arianvp
- S13: [Aurora Linux](https://github.com/aurora-silicon/linux/pull/898), commits 08edb58, fa2b725, 89ce4fe, 94e1081 (GPL-2.0, read only)
- S14: names in [tmc/apple](https://github.com/tmc/apple), generated from the system's own class lists
- S15: [Aurora Silicon](https://aurorasilicon.org/blog/hello-neo/), M2 Pro
- S16: Apple's wording as quoted by [The Mac Observer](https://www.macobserver.com/news/rosetta-ends-macos-27-apple-pages-disagree/)

Read, but not usable as a source: plans and issues of other projects without measurements. Not reachable today: two pull requests of Virtual Intel Mac and Asahi's register page.
