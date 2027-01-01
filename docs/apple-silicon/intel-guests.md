# Intel macOS on Apple silicon: the design

28 December 2026. The engine has run on Pedro's Mac in a [first try](#the-first-try-on-pedros-mac), and with our devices it [starts our own builds of Apple's public kernels](#on-linux-without-a-mac) in emulation on Linux; Apple's 10.15.7 answers commands on it on Pedro's Mac, with our own first program, a network and a C compiler. **[R]** was read in the code named, **[M]** measured there, **[E]** is our estimate or conclusion.
Before it: [the research](../research/other-processor.md) and [where Rosetta can help](rosetta-options.md).

**Goal.** Mavericks and later Intel releases on an Apple silicon Mac, as fast as Mac apps under Rosetta if that can be done. The same rules as everywhere: one macOS release per VM, the guest's files unchanged where possible, our own VMM, no saved VM states.
The Mac needs macOS 15 or newer.

**Choice.** Our Intel VMM (`vmm/hv`) keeps its devices, its direct kernel start and its tools. In place of the Intel processor it gets [Hybrid Hypervisor](https://github.com/nfzerox/VirtualIntelMacOnAppleSilicon/tree/08136f6fe7d3d8c0398f8b13db7c0b5f13bfa4e9/Source/HybridHypervisor),
the open engine by Sam Henri Gold, unchanged and pinned, with few patches of ours. A small interpreter of our own takes the kernel's first steps and the rare instructions that the engine hands back.

## On Linux, without a Mac

28 December 2026. **[M]** Our VMM with this engine runs on Linux, so most work needs no Mac:

- An ordinary x86_64 Linux machine emulates an arm64 one that has its own hypervisor (QEMU, `virtualization=on`), with Linux and KVM inside it.
- `intel-guests/engine/linux/hvf.c` answers Apple's hypervisor calls on that KVM. `intel-guests/engine/build-linux.sh` builds the engine for it, with four small changes for Swift on Linux.
- `intel-guests/engine/test/covers.py` asks the engine and our interpreter about every instruction in a kernel or a system, without running it, and lists the ones that neither knows.
- `intel-guests/recovery` takes the disk and the kernel out of Apple's recovery of 10.9 to 10.15, on Linux or a Mac, without mounting.
- `make -C vmm/hv ENGINE=...` builds the VMM: `vmm/hv/arm64/engine.c` in place of the Intel processor, `interp.c` for real and protected mode and for what the engine hands back, `x87.c` for the old floating point unit's sines, tangents, logarithms and powers, which the engine lacks.
  Both are checked against a real Intel processor with random instructions (`vmm/hv/tests/test_interp.c`, `test_x87.c`).

| Kernel, built by us from Apple's public source | Processors | How far |
|---|---|---|
| macOS 10.9.5 (xnu-2422.115.4) | 1 | First program, a child process, clean restart |
| macOS 15.6 (xnu-11417.140.69) | 1 and 4 | The same |

Of our test kernel's checks these fail: interrupts through the old 8259 chip (macOS doesn't use it), locked instructions on the interrupt controller's registers, single steps and hardware breakpoints (the engine has neither),
SSE exceptions, `rdpmc` in a program, and starting a processor a second time. One check that expects a fault from `movaps xmm0, xmm0` fails because the engine drops that instruction.

**What this can't tell:** speed (everything runs through two emulators), Apple's order of memory accesses in the processor (the emulator on an Intel machine has Intel's order anyway), and Apple's own kernels, which run on Macs only.

## Why this engine

| Engine | Whole system? | Speed | Verdict |
|---|---|---|---|
| Hybrid Hypervisor | Yes, macOS 10.4 to 26 as guests in its own app | Geekbench 5 on an M4: 1,128 | **Yes** |
| QEMU's own translator | Yes | 149 on the same Mac | Only to compare |
| Rosetta | No, programs only | 78 % of native | [No, except its processor bits](rosetta-options.md) |
| FEX, Box64 | No, programs only | 70 to 92 % of native with the processor's help | Ideas only. FEX is MIT |
| Our own | | | Months of work for what exists |

**Can it get near Rosetta by its design? [E]** For computing, yes: it translates the same way, one to one with fixed registers, paired calls and Intel's memory order in the processor, and matches Rosetta on most single instructions that its authors timed.
For page faults and starting programs, not fully: a guest's page tables have to be shadowed, and each new page costs a trip to the engine's monitor. Rosetta never pays that, since its programs use the Mac's own page tables.

**What it can do today [R]:** 64-bit code, 32-bit programs, 32-bit code in the kernel with paging on, SSE4, AVX, AVX2, FMA, BMI, AES, x87, up to 64 processors and 512 GB of memory, the local interrupt controller with its timer inside the VM.
It knows where each macOS release puts its shared libraries and shares their translation between processes. The limits that Lima lists (no AVX, 8 processors, 32 GB) were those of mid-November.

**What we read.** In full: its C interface, the Swift part that runs the VM, and the shared definitions. In the monitor and the translator: starting, interrupts, mode changes, special registers, the interrupt controller, kept blocks.
Skimmed: the code that emits each instruction, the shadow page tables, x87. Its glue for QEMU is GPL, and we only looked at where it calls the engine.

## Licences

| Part | Licence | What we do |
|---|---|---|
| `Source/HybridHypervisor` | MIT by the repository's `LICENSE` ("2026 nfzerox"). **No file has a header of its own** | Download the pinned commit at build time, keep only patches in our repository, ship the licence text. Name both the project and Sam Henri Gold |
| `recip_tables.c` in it | The same, but its numbers were read from Rosetta's results | Leave it out by a patch. Only M1 and M2 use it; there the engine can divide exactly, as it did before |
| `Tests/rosetta-emits.py` | The same; prints the code that Rosetta makes | Don't run it, don't ship it |
| `Source/vendor/qemu`, Lima's `qemu-patches` | GPL-2.0-or-later | Not used |
| Lima's scripts | Apache-2.0 | Not needed; its benchmark list is useful |

Some of its commits say that the shape of single instructions was taken from what Rosetta makes. That is upstream's own code and not a copy of Apple's file, but Pedro should know it before we ship.

## How it plugs in

```
uvm-vmm-core (arm64)
  devices, direct kernel start            as today
  struct vmm_ops                          the seam that Intel's VMX and Linux's KVM already share
    arm64 backend (new, Apache-2.0)
      small interpreter (new, Apache-2.0)  16-bit, 32-bit without paging, handed-back instructions
      engine_api.h  ->  Hybrid Hypervisor (MIT, pinned)
                          translator on the Mac, monitor and translated code in the VM
```

| Job | How |
|---|---|
| Registers in and out | `engine_get_state` and `engine_set_state`, both complete [R] |
| Memory | We allocate the guest's memory; the engine takes it with the gap below 4 GB [R] |
| Memory written by devices | **New work for us.** The engine must hear of each write by a device (`engine_note_write`), or old translations and page tables stay. Nearly all our devices write through `virtio.c`, so one place covers them; AHCI needs its own calls |
| Device access | Callbacks for memory and ports, answered by the code that serves KVM today |
| Interrupts | The engine's controller inside the VM takes over from ours. Our IO-APIC and MSI hand it vectors, and it calls back when a level interrupt ends or another processor has to start |
| Waiting (`hlt`) | Inside the engine, without our help, while its interrupt controller is on [R] |
| Clock | The engine makes Intel's counter from the Mac's 24 MHz one. We set 1 GHz and tell the kernel the rate in CPUID leaf 0x40000010, as today, so that it doesn't measure it |
| Processor model | A fixed table in place of the Mac's own CPUID, since the Mac has none |
| Stops | In its hybrid mode the engine returns an instruction that it doesn't know. The interpreter runs it or raises the exception, and the engine goes on |

`cpuid` in `misc.h` and the counting functions in `atomic.h` are the only Intel assembly outside `vmm/intel` in our way; with stand-ins for those two files, 71 of 71 files pass clang's syntax check for arm64.
On Linux the same code can be built and tested, except the engine itself: GitHub's arm64 machines have no KVM, and its Macs don't let a VM start another.

## The kernel's first steps

XNU's own source shows how little there is ([`start.s`](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/x86_64/start.s)):

- **First processor:** 32-bit, no paging. It sets PAE, loads a page table that is ready in the kernel file, turns on long mode and jumps. A few dozen instructions, then the engine takes over.
- **Other processors:** a page of 16-bit code that loads a segment table and turns on protected mode, then the same path.

The interpreter needs 16-, 32- and 64-bit decoding, segments, control registers and faults, for a small set of instructions. It stops loudly at any other. We check it against a real processor: the same steps through KVM on an Intel Linux machine, register by register, with
kernels that we built from public source.
Which instructions the engine hands back in a full start is only known after a first run; the engine can list them.

## Which releases need what

| Release | Processor model | Why |
|---|---|---|
| 10.9 to 12 | Both work: Penryn class without AVX, or Haswell with AVX2 | Upstream gives Haswell to 10.8 and newer by default and Penryn on request [R]. We measure which starts sooner |
| 13 and newer | Haswell, with AVX2 | On Intel Macs, Apple ships only the libraries for Haswell since macOS 13 ([khronokernel](https://khronokernel.com/macos/2022/06/22/VENTURA-DYLD.html); upstream says the same [R]). Whether recovery is the same is not checked |

The upstream project runs 10.4 to 26 with these two models, by its own account. Nothing that a release needs is known to be missing [E].

## Programs that Apple encrypted

Up to macOS 10.15, Apple encrypted the code of a few of its own programs. 28 December 2026, from reading and from looking at files; nothing was decrypted, and this page names no key.

**How it works.** A flag in the program's file marks the encrypted part. The kernel decrypts it page by page, through a driver of Apple's, "Dont Steal Mac OS X", that asks the Mac's system controller (SMC) for two keys.
Without that driver's answer the kernel prints "Waiting for DSMOS..." and the program doesn't run ([`page_decrypt.c`](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/page_decrypt.c)). With no SMC or a wrong key the driver stops the whole system, by the wiki named below.

**Which programs.** In the full system: Finder, Dock, loginwindow, SystemUIServer, mds, ATSServer and Rosetta's own; none since macOS 11, by the [Apple Wiki](https://theapplewiki.com/wiki/Dont_Steal_Mac_OS_X.kext). In recovery **[M]** (`intel-guests/recovery/protected.py`):

| Recovery of | Programs looked at | Encrypted |
|---|---|---|
| 10.15.7 | 1,454 | None |
| 10.14.6 | 1,446 | None |
| 10.13.6 | 1,424 | One, `fontd` |
| 10.12.6 | 1,438 | One, `fontd` |

So recovery of 10.14 and 10.15 has no program that needs the key. The driver asks for it all the same, and stops the system without it: see below.

**How others do it.**

| Who | How |
|---|---|
| Our Intel VMM on an Intel Mac | Asks that Mac's own SMC when the guest does. Stores and logs nothing |
| QEMU | Has the SMC as a device; the user gives it the key, else a dummy one that macOS refuses. Patches to ask the Mac's own SMC were sent to its list by Pedro ("hw/misc: applesmc: use host osk as default on macs", April 2022) and by Vladislav Yaroshchuk ("isa-applesmc: provide OSK forwarding on Apple hosts"); as far as we could see, neither went in |
| Virtual Intel Mac, the app around the engine | Gives QEMU's device a key that stands in its source, and loads VirtualSMC through OpenCore as well |

### Pedro's decision

28 December 2026: the VM gets the two values. The VMM asks the Mac it runs on first, on every Mac. If that has none, as on an M5 (5.), it takes them from a file that its user names.

1. **What it asks for:** the driver reads two values from the SMC, 32 bytes each, and compares or uses them as the key above. If the SMC says that it has no such value, the driver panics: "DSMOS: SMC read error K0: 132" [M]. This page said here that an Apple silicon Mac has no such values. That was a guess written as a fact: the test ran in a sandbox that lets no program near the SMC, so it would have failed on any Mac. Asked outside the sandbox, the M5 Max's SMC gave the same answer, "no such key", through Apple's driver [M]; an output that Pedro sent shows both read from an Apple silicon Mac's SMC without that driver.
2. **When:** 24.6 s into the usual start of 10.15.7's recovery, about 6 s after macOS began to load its remaining drivers. In single user mode it never came, in 19 starts of up to 13 s [M]. Our conclusion [E]: nothing loads it there, so it wouldn't come later either. That was not seen.
3. **What works without it:** everything before that point, so commands, compilers and the network, as the table below says. Windows and the services of a usual start need a system that goes on past it.
4. **On an Intel Mac today:** our VMM asks that Mac's own SMC when the guest does, stores nothing and logs nothing. That is the Mac's own key on Apple's own hardware.
5. **On Apple silicon:** `UVM_VMM_SMC_KEYS` names a file with the values, 64 bytes, for a Mac that doesn't give them, and the user of the VM supplies it. If there is neither, the VMM's message says so.
   **Under macOS, the controller of Pedro's M5 Max doesn't know them [M]**, asked with [`smc-keys`](../../intel-guests/smc-keys/smc-keys.c) outside any sandbox. `#KEY`, which every Mac has, is described and read as it should be, also with a plain read that asks nothing about the key before. OSK0 and OSK1 answer both ways as a made-up key does: 0x84, no such key. The controller names all 3,796 of its keys by number, and none begins with OSK.
   **Apple's driver doesn't hold them back [R]**, read in the kernels of 26.6.2 for M5 Max, M1 and M2 with [`look.py`](../../intel-guests/smc-keys/look.py): it passes the question on with the key's name and gives back the controller's result. What it refuses itself, a few keys such as EFBS and EFMS to programs without Apple's permission, gets another answer, 0xe00002c1. Neither name stands anywhere in these kernels, and the driver that asks for them isn't in there, so macOS on Apple silicon doesn't use them.
   Asahi Linux's m1n1, running in place of macOS, does read both, 32 bytes each, by an output that Pedro sent; which Mac that was we don't know. Whether the M5's chip lacks them or hides them once macOS runs is open. Only m1n1 on that Mac could tell, which needs lowered security, and nothing here depends on it.
   Neither the values nor anything made from them goes into this repository, its logs, releases or pages, and uvm brings none along. If there is no file and the Mac gives none, the guest hears "no such key", as before, and the driver stays as Apple made it. macOS 11 and later has no encrypted programs; whether its driver still asks has to be looked at before we promise windows there.

### How much of uvm's work comes before that driver

By reading what the same recovery does on GitHub's Intel Macs with our own first program (`docs/guest-versions.md` of the versions work, 10.15.7, 3 of 3 starts) and in single user mode here. "Yes" means nothing in it needs a driver that isn't in the kernel file.

| Work | Before it? | Why |
|---|---|---|
| Start, our own first program, the agent | Yes [M] | The first program is ours and starts no driver loader. Commands go over a small shared disk, as 10.15 has no vsock; its disk driver is in the kernel file |
| `uvm run` with a command, files in and out, layers | Yes | The same disk driver |
| Network and names | Yes [M] | The network card's driver is in the kernel file, the address comes from our own program |
| A build with command line tools | Yes [M] | Compilers are plain programs. They have to come as a layer: recovery has none. Apple still offers the ones for 10.15 (clang 12, 0.4 GB, `swcdn.apple.com`), and the recovery has every library that clang, the linker and make load [read, 28 December 2026] |
| GitHub's runner | Probably | It needs what the lines above need. Never tried on 10.15 |
| Whatever asks Apple's launchd for a service | Partly | Services can be started one by one; the usual full set would load the remaining drivers and so this one |
| Windows, Terminal, Safari, Xcode's simulators | No | |

**On the M5 [M], 28 December 2026:** 10.15.7 with our first program, 4 of 4 starts, two with 1 processor and two with 4. The first command was answered 0.53 to 0.66 s after the VMM started. A file that the start before had left was there, the network card had its address, a name was found and its web server answered, and the stop was clean.
The driver was never loaded. Clang 12 with its linker and make built 23 files of C in it, and the programs ran.

Apple's packages are checked without a Mac: the digest of a package in Apple's list isn't that of the file but the SHA-1 of the package's own packed table of contents, which holds the hash of what is in it.

## Speed against Rosetta

28 December 2026, M5 Max, one processor in the VM, `run.sh speed`, best of 5, in ns a step unless it says ms [M]. The first run is the engine as it was, the second has the fix below; the Mac itself was a little slower in the second. Copying, files and hand-overs between threads are left out: the sandbox may slow down the Mac's own runs there, and perhaps those of processes and programs too.

| Job | Mac | Rosetta | VM | VM to Rosetta | In the first run |
|---|---|---|---|---|---|
| Whole numbers (SHA-256's rounds, 64 bytes) | 149 | 230 | 221 | 0.96 | 0.98 |
| Floating point and vectors | 8.9 | 10.6 | 11.2 | 1.06 | 1.06 |
| Sorting, a number | 56 | 74 | 83 | 1.12 | 1.16 |
| Following a list of 16 MB | 27.0 | 32.2 | 31.7 | 0.98 | 1.18 |
| A system call | 89 | 177 | 211 | 1.19 | 1.20 |
| Jumps that can't be foreseen | 2.2 | 7.5 | 8.0 | 1.07 | 1.31 |
| **A process that ends at once** | 0.43 ms | 1.91 ms | 1.65 ms | **0.86** | 1.52 |
| Starting a program | 0.98 ms | 6.03 ms | 12.6 ms | 2.09 | 2.23 |
| 4 KB of new memory | 130 | 487 | 1,277 | 2.62 | 2.50 |

**Where the slow ones lose it** (the engine's own counts [M], shares [E]):

- **Processes:** each new one had about 900 pieces of code translated again, at 1.2 µs each and as much again around it, though 73 % of them lay unchanged in the same memory a moment before. The engine does look for such pieces, but its table had one place for an address, whatever process it belonged to,
  so processes that take turns pushed each other out. **Fixed by one line**, and the pieces of a page now come back together. On Linux, 100 processes taking turns by three translate 63 to 134 pieces again in place of 1,439. Estimate for the M5: 2.6 ms becomes 1.3 to 1.7.
- **Programs:** about 3,500 pieces are translated again for each start, some 9 of its 13 ms [M]. Recovery systems up to 15.4.1 hold their libraries as single files without a cache, so each program loads some 40 of them, at an address that the kernel draws anew each time, and code translated for one address doesn't fit another.
  macOS can start a program without random addresses, for debuggers, and passes that on to all that the program starts. `run.sh fixed` starts one program 60 times each way: **11.3 ms with random addresses, 5.2 ms with fixed ones**, Rosetta 5.0 and 4.8 [M]. See [the option](#fixed-addresses-an-option).
  Our first try did nothing: it changed the two functions of the kernel that say how many addresses there are to draw from, and in Apple's own kernels nobody calls them, since the compiler has put their bodies into the caller (`recovery/calls.py` shows it for 10.13.6, 10.14.6 and 10.15.7). That change is out again.
- **New memory:** one page fault takes 1.1 µs here. Rosetta's 456 ns are a quarter of one, since the Mac hands out 16 KB at a time and the guest 4 KB. For each fault we are the faster one, so there's little to win but fewer faults.

### A build, the measure that counts

What a runner does: 24 C files and 3 links with Apple's clang 12, M5 Max, 4 processors in the VM, `run.sh build` [M].

| | Mac (arm64 half) | Rosetta | VM | VM to Rosetta |
|---|---|---|---|---|
| One at a time | 1.12 s | 2.49 s | 9.8 s | 3.9 |
| Four at a time | 0.33 s | 0.71 s | 7.0 s | 9.9 |

The VM had random addresses in this run. Its engine translated 7.07 million pieces for three builds and some small steps, and brought back 51,000 [M]. Per clang that is about 85,000 pieces, and the shares of one clang's 400 ms are [E]:

| Cause | ms of 400 | How we know |
|---|---|---|
| Clang's own code, translated anew for each file | 170 to 210 | 85,000 pieces less those of the start, at 2.3 to 2.8 µs with the trip out of the VM (1.6 µs of it in the translator) |
| Start of the program and its loader | about 60 | `clang --version` takes 62 to 65 ms [M]; most of that is translation too |
| Page faults | about 20 | At 1.1 µs each |
| The compiling itself | about 100 | What Rosetta takes for the whole of it |

**Why four processors hardly help:** one lock guards the translator, so only one processor translates at a time. About 5.9 s of the 9.8 are inside it and don't shrink, the other 4 s do: 5.9 + 1.0 = 6.9 s, and 7.0 were measured. No second cause is needed to explain it, which doesn't prove that there is none.

So both have the same cure: don't translate clang 24 times. **First step, fixed addresses** ([the option](#fixed-addresses-an-option)): the engine keeps the pieces of a program that has ended and compares them with the memory before it uses them again, which random addresses make worthless. A second run on the M5 [M], one start each way:

| | Random addresses | Fixed | Rosetta |
|---|---|---|---|
| One at a time | 10.2 s | 5.7 s | 2.5 s |
| Four at a time | 8.2 s and 8.3 s | 6.6 s and 6.8 s | 0.70 s |

The estimate was 4 to 5 s and about 2 s, so for four processors it was wrong. The counts say why. Fixed addresses still left 3.8 million pieces to translate, and 4.0 million more were brought back one by one. Each address space had its own copy of them: clang's driver, the clang that it starts, and that four times over. At least 1.1 million were made while the same piece was in use in another process, 0.6 million while an ended process still had it, and the store of pieces ran full four times, which throws all of them away. All of that went through the one lock.

**Second step, one translation for all processes** (`intel-guests/engine/shared.h`, 28 December 2026): when a second address space reaches a page of code in the same memory at the same address, the page gets pieces of its own that belong to no process. They stand until somebody writes to that memory. A process that starts takes over what others have used of a page at the first touch of it, and one that ends has nothing to throw away.
What makes it safe: such a piece never leaves its page by a direct jump. Every way to another page goes through the table of the process that runs, and an entry gets in there only after that process's own page tables have led to the same memory. The price is a few instructions for each jump between pages.

On Linux, in emulation, a program of 1,100 pieces started 24 times needed 2,000 new pieces in place of 7,600, and what died with its process went from 27,400 to 2,000 [M]. `intel-guests/engine/test/pages.c` lets 25 processes, four at a time, put other code at each other's addresses, write to shared code and change a page that a call is about to return to: each always ran its own. With the rule for page tables taken out on purpose, the same test finds 2,300 wrong results. `UVM_VMM_ENGINE_SHARE=0` turns the sharing off.

On the M5 [M], 28 December 2026, one start each way, seconds:

| | Fixed, before | Fixed, shared | Random, shared | Rosetta |
|---|---|---|---|---|
| One at a time | 5.7 | 5.5 | 10.9 | 2.7 |
| Four at a time | 6.6 and 6.8 | 3.8 and 4.1 | 8.5 and 8.7 | 0.75 and 0.74 |
| Pieces translated, all in all | 3.8 million | 0.46 million | 7.0 million | |

With random addresses it does nothing, as expected: no page of clang is at the same address twice. With fixed ones the translator has an eighth of the work left, and four processors now help. One at a time gained almost nothing though, so translation wasn't what it waited for any more. What is left is not taken apart yet; the counts show two candidates: the tables that find a piece ran full 3,828 times instead of 129, and 1.26 million page faults of the programs are answered one by one.

Tried and left out: handing the pieces of an ended process to whichever process starts next. It saved 13 % when many idle processes came and went in between, and nothing when only the build's own processes took turns.

### Fixed addresses, an option

Since one translation serves a program at any address (29 December, [intel-speed.md](intel-speed.md)), this brings 4 to 7 % in a build and no longer half, so there is little reason left for it.

`uvm.aslr=0` among the kernel's arguments makes our agent start commands without random addresses, and all that they start inherits it. It's off by default, changes nothing in the kernel or in Apple's files, and leaves other processes alone.

- **What it costs:** random addresses make it harder to turn a fault in a program into an attack. Without them, an attacker who finds such a fault in a program in the VM knows where its code is. For a VM that builds one job and is thrown away that may be fine; for one that opens strangers' files it isn't.
- **When it helps:** Intel guests on Apple silicon, for programs that start again and again. On Intel Macs nothing is translated, so there is nothing to gain.
- **On a Mac with little memory** (less than twice the VM's and 4 GB more) the engine keeps no pieces of ended programs. The shared ones stay, so the option helps there too.

## How we win start time

Our Intel VMM starts 10.9.5's recovery up to the first command in about 5 s on GitHub's Macs. For the engine we have no figure, and Lima's 93 s for a full Linux with first setup says little.

| Cut | How | State |
|---|---|---|
| Direct kernel start | As today: no firmware, no boot loader | Exists |
| Kernel prepared once per base | As today | Exists |
| **Translations kept between starts** | The engine already revives a dead block after comparing the guest's bytes with those it was made from. We save shared blocks to a file per base and load them as dead ones. Its memory always has the same address, so the code fits the next start | **Done on Linux:** a second start of our kernels translates 3 % of what the first did (`intel-guests/engine/kept.h`, [how](../journey/notes/2026-12-28-kept-translations.md)). Not yet: code that only one program uses |
| Translated when the base is made | Start the new base once and keep what it used | New |
| Same addresses each time | A kept block fits only the address it was made for. We choose the kernel's. The libraries' place is drawn by the kernel at each start; our first program can start others without that, by macOS's own setting | Done as an option, `uvm.aslr=0`; weakens a protection, so it's off by default |
| One page table for kernel and programs | The guards against Meltdown swap page tables at each call. XNU has no switch for it, whatever the processor says. The engine knows XNU's code for it and leaves the swap out, since Apple silicon doesn't have that fault | Exists in the engine |
| Fewer trips out of the VM | One trip costs about 0.9 µs. Virtio devices with few signals, no polling | Mostly exists |

The file holds translated code of Apple's kernel and libraries. It stays on the Mac where it was made and never goes into an image, a registry or a release. It holds no state of a VM, so it isn't a saved VM.
A VM may read it, not write it: one guest must never plant code for the next.

## A first window: the plan

What it takes until 10.15.7's own recovery shows its Utilities window, and Terminal from there, in a window on the Mac. 28 December 2026, a plan. The start with a screen has run on Pedro's Mac up to the driver above: a progress bar, macOS's graphics drivers loaded after 19 s, no window yet.

| Part | What there is | What's missing |
|---|---|---|
| Screen | `pci_fbuf.c`, a plain screen of 32 MB that the guest writes straight into. With our firmware, recovery drew on it on Intel Macs. The engine can give the guest such memory without a stop for each write (`engine_map_direct`), and the VMM already uses that call | Nothing: the direct kernel start now puts the screen into the kernel's boot arguments. On Linux, our 10.9.5 and 15.6 draw their progress bar on it [M] |
| Drawing | The guest's processor draws. Apple's window server does that by itself when the card is a plain screen | Nothing for the first window. Speed is unknown; a full screen of 1280 x 800 is 4 MB |
| Start | Single user mode today | The usual start without `-s`, where recovery's own launchd brings up the window server and Utilities. No program in 10.15.7's recovery is encrypted, so no key is needed. The first look shows which of its services wait for something that our VM lacks |
| Picture on the Mac | `dump=DIR` writes the screen to a file every 5 s; the Apple silicon app shows a guest's screen from an `IOSurface` | The screen's memory has to be such a surface |
| Mouse and keys | `uvm-window` posts them inside the Apple silicon guest, through our agent | The same program for Intel and 10.15. A USB mouse and keyboard would leave the guest unchanged, but our VMM has no USB |

**Order.**

1. The boot arguments, tried on Linux with our own 10.9.5 and 15.6. **Done.**
2. On his Mac, 2 min (`run.sh screen`): 10.15.7 without `-s`, a picture every 5 s, no window yet. That answers the largest question, whether the window server starts.
3. The same picture live in a window, look only.
4. Mouse and keys, then Terminal alone, one guest window to a Mac window, as the Apple silicon side does.

A real graphics card for the guest comes later and is a subject of its own.

### The first start with a window, and where its time goes

28 December 2026, 10.15.7's own recovery with all its drivers on Pedro's M5 Max, one start, the two keys from his file. The language window came after 125 s.

| Seconds | What | Cure |
|---|---|---|
| 0 to 12.7 | The kernel, launchd, Apple's start script up to the language program's start | The kernel alone needs 0.5 s without the scripts and most drivers |
| 12.7 to 17.7 | Not explained yet | The next run records which program starts when |
| 18.1 to 23.4 | `ACPI_SMC_PlatformPlugin` waits for `AppleIntelCPUPowerManagement` until its time is up | `UVM_VMM_ACPI_PLUGIN=1`, written, not tried |
| 23.7 | Dont Steal Mac OS X is content | |
| 23.7 to 30.7 | Up to the window server, not explained yet | As above |
| 30.7 to 34.8 | Up to the language program's own window code | |
| 34.8 to 124.9 | The language program waits for a Bluetooth keyboard and mouse, three times 30 s | None that Apple offers: see below |

So 90 of the 125 s are no work at all, and the engine has no part in them. What we first took for a cure was wrong: `lca_has_keyboard` and `lca_has_mouse` are values in the NVRAM, not kernel arguments, and by the program's flow ([`words.py`](../../intel-guests/recovery/words.py) shows it) they only answer a question that comes after the wait.
The program asks for a Bluetooth controller for 30 s before it decides anything, once more when it goes on, and a third time before the language window. A language in the NVRAM (`prev-lang:kbd`) takes away that window and the third wait. The two others stay on any Mac or VM without Bluetooth, so Apple's own way to the Utilities takes 60 s longer there [M: 111 s to the Utilities, one start].

**Without Apple's installer** Terminal's window is there after 35.6 s, opened by our agent as a job of Apple's launchd, and takes what our agent types [M, one start]. Terminal needs `__OSINSTALL_ENVIRONMENT`, which recovery gives its programs; without it, it asks for a login. What's in the 35.6 s: 5 s for 25 small RAM disks that `/etc/rc.cdrom` lays over folders of its read-only disk, 8 s in which `kextd` reads the descriptions of 380 drivers, 5.3 s for the power driver, and 6 s until the window server that aren't explained yet. The step `quick` leaves out the first and has Apple's `kextcache` prepare the second.

**With that, 15.5 s** [M, one start], a shell in Terminal and Apple's Utilities beside it. The agent is there after 2.2 s and not 7.3, `kextd` is done after 2.1 s and not 19. In that run the power driver still waited its 5.3 s. In another one, Apple's own start with `UVM_VMM_ACPI_PLUGIN=1`, the wait was gone: macOS took `X86PlatformPlugin`, and Dont Steal Mac OS X came 0.7 s after the graphics and not 6 [M]. Both together come next, three times from the same disk, to see what macOS keeps there from start to start.

**All of it together** [M, Terminal's window counted from the VM's start; the first start on a new disk is always slower]:

| Step | What it adds | First start | Later starts |
|---|---|---|---|
| `quick` | The cures above, all at once | 11.6 s | 8.5 and 8.8 s |
| `small` | Eleven services less that no window asks for: push messages, Find My, Wi-Fi's firmware and the like | 10.3 s | 7.8 and 7.9 s |
| `linked`, on `small`'s disk | The drivers that such a start loads are linked into the kernel file already, by Apple's own `kextcache`, run once in the VM on the kernel without its drivers | 11.4 s, with Apple's kernel file | 7.7 and 7.0 s, against 8.0 s for Apple's kernel file in the same round; in a second round 7.4 and 6.7 s against 7.5 and 7.9 s |

Tried and dropped: fixed addresses for programs, so that last start's translations fit again (`UVM_VMM_FIXED_ADDRESSES=1`), brought nothing here. Only the kernel's translations and those of libraries that all programs share are kept, and in this recovery there are none of the second kind. `kextcache` with `-all-personalities` took 11.4 s.

**A recovery has no cache of the system's libraries.** A full macOS has one file with all of them, linked beforehand and at the same place in every program. In the recoveries of 10.9.5 to 10.15.7 every program finds, maps and links hundreds of files itself, each at another address, so the engine translates the same code again for each. `update_dyld_shared_cache`, which makes that file, is in all of them. What it took in 10.15.7:

- It goes by the lists of files that packages leave behind, and recoveries have no such lists. Its other way, `-search_disk`, finds no library in this release, as it writes the paths with two slashes. So the Mac's `mkbom` makes a list.
- It leaves out every library that names a missing one, even one that it may do without; 96 are missing. [`uvm-stubs`](../../intel-guests/stubs/stubs.c) puts empty ones in their places. A program that loads one of the 96 by name then finds an empty library, where Apple's recovery has none.
- Then the cache was there, 541 libraries in 0.47 GB, and Terminal took 10.0 s, longer than without. We had made it with `-dylibs_removed_in_mastering`, for a disk without the libraries' own files. They are still there, and then the loader takes the file. Programs looked through the cache and linked everything themselves all the same: reads of the shared region went from 1,391 to 133,470 pages, and the code still ran at 0x10… addresses.
- Without that option a library comes out of the cache if its file has the time and the number that the cache holds. Not run yet.

In 10.7 to 10.12 it's simpler: there the tool goes by lists of programs in `/var/db/dyld/shared_region_roots` and takes what these need (read in its public source). 10.8.5, 10.9.5 and 10.10.5 have only 42 to 50 MB free, so [`grow.pl`](../../intel-guests/second-try/grow.pl) makes the disk image, its partition and its HFS+ volume 1 GB larger before the VM starts. Checked on all six on Linux with `fsck.hfsplus`. `./run.sh old-cached` does all that and starts Terminal; not run yet.

There is no yardstick on an Intel Mac: on GitHub's we have only macOS 15's recovery with windows, whose language window took 140 to 160 s there and which doesn't look for Bluetooth.

What starts what in 10.15.7's recovery, read on Linux: `com.apple.install.cd` runs `/etc/rc.install`, which starts the language program. The window server has no "start at once", launchd brings it up when the first program asks for it. So an own fast start needs neither the installer's scripts nor the language program, only the jobs that a window asks for.

## All of an Intel macOS, not only its recovery

**All of 10.15.7 runs on an M5 Max, with its desktop and Terminal** (29 December 2026). The recovery in the VM put 489,250 files on the new disk in 108 s, library cache included. The first start makes the test user; the others log in by themselves. From the VM's start, with Apple's own kernel file, four processors and 4 GB:

| Start | Agent | First command answered | Dock's process there | Terminal's window there, asked for right after the Dock |
|---|---|---|---|---|
| second | 1.6 s | 2.7 s | 5.9 s | 10.2 s |
| third | 2.2 s | 2.8 s | 6.0 s | 8.9 s |
| fourth | 1.8 s | 2.8 s | 5.7 s | 9.1 s |

**With a kernel file that holds the loaded drivers**, made by Apple's `kextcache` in the first start, the disk's loader of drivers has less to do and the desktop comes 1.4 s earlier [M, next round, one start each]:

| Start | Agent | Dock's process there | Terminal's window there |
|---|---|---|---|
| second, new kernel file | 1.5 s | 4.2 s | 8.3 s |
| third, new kernel file | 1.3 s | 4.2 s | 7.5 s |
| fourth, Apple's kernel file | 2.1 s | 5.6 s | 8.8 s |

Some 20 s of processor time go by until the system is quiet, spread over 200 programs that start at once after the login. That fills four processors between the Dock and Terminal's window. What they do then is to be sampled (`UVM_VMM_ENGINE_PROFILE`).

None of the last start's translations served these starts (1.2 million blocks made anew, 0 came back). Two causes: the file of them was over the size that we took, and the shared libraries came to another address each time. 10.15's loader follows `-disable_aslr` only where System Integrity Protection's flags say that the system is one of Apple's own (0x10, read in its public source). Both are changed. Now 540,000 to 650,000 of 1.2 million blocks come back, yet Terminal's window comes no earlier: 7.9 s against 7.5 the round before. So making translations isn't what those seconds are spent on. Eight processors do help: 6.2 s, with 1.8 s in place of 3.6 between the Dock and `open` coming back [M, one start each with the Mac to itself].

The desktop itself is drawn between second 5.6 and 9.5. A command typed into Terminal by our agent answers in its window [M, one round]. 221 programs run by then.

Two faults of the round before, cured: macOS asked what to do with "an unreadable disk", which was the small one that carries our agent's commands (it now has a partition of the kind `Apple_Boot`, which Apple's disk service leaves alone by its public source), and our test opened Terminal in the session of user 501 when the user was 502.

| Release | Download | Apple's package of the system | Unpacked | Files and folders |
|---|---|---|---|---|
| 10.15.7 | 7.7 GB | `Core.pkg`, 7.5 GB | 14.5 GB | 489,250 |
| 10.14.6 | 5.5 GB | 5.3 GB | 12.2 GB | 461,386 |
| 10.13.6 | 4.7 GB | 4.5 GB | 10.8 GB | 423,210 |

**How the disk is made.** Apple's installer needs a Mac that it knows, its services and a restart. What it does with the system is little: it unpacks one package and runs a few small scripts. So the release's own recovery, started in the VM to a shell, makes an HFS+ volume and unpacks that package with Apple's `ditto`. Then:

- 10.15 keeps the files that change (`/private`, `/Library` and others) as a template, for its second volume. They are copied to where they belong, as there is one volume here.
- Apple's own `update_dyld_shared_cache` makes the library cache, which isn't in the package. The list of files that it goes by is in the package.
- "Set-up done" is one empty file. A test user comes from Apple's `sysadminctl` at the first start and logs in by itself.
- Our agent is one more service of launchd. The kernel is the one on the disk, unchanged.

**What differs from a Mac's own 10.15.7:** HFS+ in place of APFS, one volume in place of two, and no recovery beside it. Apple's own recovery of that release runs from HFS+ too, on the same kernel.

**The check:** Apple's signature on the package around it all, by `pkgutil`, and the sum in it for the disk image. Apple's list of the installer's pieces (`InstallESDDmg.chunklist`) fits neither the package nor the image in it, in 10.15.7 and 10.13.6.

**The recoveries of 10.8.5 and 10.7.5 answer commands** on the M5 Max since 29 December [M, one start each]. 10.8.5 did at the first try, after 6.2 s with other work beside it. 10.7.5 needed one change: `AppleIntelCPUPowerManagement` stops at an instruction that our virtual processor doesn't offer, by the registers MONITOR, so for 10.7 that driver isn't started (`UVM_VMM_NOT_LOADED`). Its first command came after 67 s, 60 of them two waits in which nothing runs. The cause: 10.7 takes the bus clock times a ratio for the processor's clock, also in a VM, and ours gave it 1 GHz and 10. So its clock ran ten times slow, and a wait of 5 s took 50. With a ratio of 1 the clock stood still: at 1 GHz or less that kernel's factor from ticks to nanoseconds doesn't fit into its 32 bits (`rtc_set_timescale`, read in the public source). So 10.7's processor now runs at 2 GHz by its clock (`kcboot_clock_by_ratio`), and the first command comes after 7.4 s [M, one start, other work beside it]. The wait of 5 s itself is Apple's, in single-user starts of every old release: the kernel counts itself as busy until `kextd` has started, which doesn't run there (`IOStartIOKit.cpp`, `IOUserClient.cpp`).

**Terminal alone in the old recoveries**, by that hook in place of the language window, shows its window with a shell that answers in five of six [M, 29 December, three starts each, four processors, with other VMs beside them, so upper bounds]:

| Recovery | Hook reached, after the window server's job | Shell in Terminal's window | The day's first round |
|---|---|---|---|
| 10.12.6 | 6.2 to 7.4 s | 19.6 to 21.5 s | 40.4 s, under a progress bar |
| 10.11.6 | 4.4 to 5.9 s | 13.9 to 17.3 s | 35.5 s |
| 10.10.5 | 4.9 to 7.0 s | 10.9 to 11.9 s | 13.1 s |
| 10.9.5 | 2.5 to 4.1 s | 4.8 to 8.1 s | |
| 10.8.5 | 3.5 to 5.0 s | 5.7 to 7.8 s | |

What was cut: the window server of those releases waits until no driver is busy any more. `IOBluetoothFamily` looks for a Bluetooth chip for 30 s, and `ACPI_SMC_PlatformPlugin` waits 5 s for a driver that a VM doesn't have; both aren't started now, in 10.7 to 10.12. Apple's `preheat.sh`, which reads a few hundred libraries ahead for a DVD's sake, is off (some 5 s). In 10.8.5 the kernel panics when `ApplePolicyControl`, a driver for Macs with two graphics cards, starts and reads through a null pointer; it's left out too.

Next to be cut: Apple's `/etc/rc.cdrom` lays a small memory disk over each of 12 to 16 folders that programs write to, one after the other, as a DVD can't be written. That is 1.9 s in 10.8.5 and 3.4 s in 10.12.6 of each start [M]. One disk for all of them does as well (`guest/var-in-memory`): with it 10.10.5 shows its shell after 8.8 s and 10.9.5 after 5.2 s [M, one start each, other VMs beside]. Two tries went wrong first. Laid over `/private/var` in Apple's way, `mount -o union`, the disk takes no file in a folder that exists on the system's disk below it: 10.10.5 never showed a shell, 10.11.6 and 10.12.6 took 7 s longer. And 10.10.5's kernel kills `ditto` that early in a start; `cp -pR` lives. Only folders that Apple's script covers too go into memory, as the sandboxes of Apple's services know the others, such as `/Library/Preferences`, by their usual paths and are refused behind a link.

The first try, to write to the system's own disk, was wrong for all but 10.15: **programs tell a recovery by a system disk that can't be written.** 10.14.6's CoreText then calls `OTSVG`, a library that its recovery lacks, and Terminal ends (`IsBaseSystem`). 10.13.6's font service puts itself into a sandbox whose rules its recovery lacks and ends every ten seconds, so Terminal waits for ever (`libATSServer`). Both read on Linux, both seen in every start on the M5 Max [M, 8 and 5 starts]. With the system's disk left read-only 10.13.6 shows Terminal after 34.3 to 36.5 s [M, three starts] and 10.14.6 after 11.4 s [M, one start]. 10.13.6's window server waits for the same two drivers as the older ones', until second 30.5; a start without them comes next. The larger part is the missing library cache: 1.5 million blocks translated in 10.8.5's start and 2.4 million in 10.12.6's, for a single window.

**What the recoveries still waited for** (29 December, 10:00 to 11:15 UTC, with other VMs beside, so upper bounds [M]):

- **Windows that nobody shows.** Each start had some 3 s in which Terminal ran, had drawn its window, and the screen stayed grey. The window server holds back all it has to show until a program of the login tells it to begin, or 3 s have gone. A recovery with Terminal alone has no such program. `tools/show.c` makes that one call (`CGSInitialEnableOfDisplayUpdates`, `SLS…` in the newer ones; it's in every release from 10.7.5 to 10.15.7). The first picture then comes after 2.8 to 3.1 s in 10.8.5 and 10.9.5, 3.1 to 3.8 in 10.10.5, 4.4 in 10.7.5, where windows came after 4.4 to 5.4 s before. 10.15.7 has the wait too: its window was there after 4.49 and 5.58 s and on the screen after 5.38 and 6.40, so the call is in its start now as well: the picture changes 0.05 to 0.13 s after the window is there [M].
- **A list of all fonts, made anew at each start.** Apple's font service keeps none in a recovery: it asks whether the system's disk can be written, in 10.15.7 whether it's a recovery at all (`os_variant_is_recovery`), and then makes the list in memory, 1.4 s of 10.15.7's start and 2.2 s of 10.11.6's. But it takes one that lies ready in its own framework (`ReadOnlyDB/fontregistry.readonly`). So the base's first starts have Apple's service make the list once, by its own rules, and put it there. 10.10.5's shell comes after 2.8 to 3.2 s in place of 4.5; 10.11.6 gains nothing, as it waits for something else. In 10.13.6 to 10.15.7 the first try put a broken list there, 20 bytes long, as those recoveries have no `basename`; whole since the round below.
- **The loader of drivers.** `kextd` uses 2.9 s of processor time in 10.15.7's start and 1.4 in 10.13.6's, and 10.11.6's window server goes on only after its last driver, at 6.5 s. A kernel file with those drivers in it, made once by Apple's `kextcache`, takes that away: see below.
- **10.12.6 has no cache of its libraries yet**, so it's the slowest. Apple's tool stopped, saying that it can't find Security. It knows a library by the id in it, and our 43 empty stand-ins all had the same one, so it kept one of them and dropped each library that names another. Each has its own now, and Security is in [M]. The tool then stopped at `SystemMigration`, which asks a stand-in for a class that's not in it. Leaving such a library out leaves out all that need it, and in 48 steps that reached Security again, without which the tool itself doesn't start [M]. So the stand-ins now have every name that anybody wants from them, each with the address 0, which is what a program finds for a library that isn't there. With them the tool makes its cache, and the base is ready in 10.1 s [M].

- **The kernel's half seconds.** In 10.12.6 the window server stood 3 to 4 s in `getattrlist` and `stat` of plain folders such as `/System`, the font service too, with an idle processor. Root never waited, users 88 and 501 exactly 0.50 s again and again [M]. For any user but root the kernel asks a service who is in a folder's group. As long as no `opendirectoryd` has registered for that, `kauth_resolver_submit` sleeps half a second and then goes on without an answer, for each question anew (Apple's public source, `bsd/kern/kern_credential.c`; the sleep is meant for a machine whose processor such a program would keep from the service). The VMM takes the sleep out of the loaded kernel, so that the same answer comes at once; the place is there once in each kernel from 10.7.5 to 10.15.7. `UVM_VMM_GROUPS_WAIT=1` leaves it in.
- **Not the cause:** macOS's brake on disk reads of programs of low rank (`lowpri_throttle_enabled`), our first guess for the same standstill. Switching it off changes nothing [M].

**10.15.7's Recovery shows Terminal after 1.93, 1.93 and 2.00 s with all of these** [M, 29 December, 11:33 UTC, three starts in a row, other VMs beside them]; that morning it took 6.3. The same disk with Apple's own kernel file takes 3.65 s, so 1.7 s of it are the loading of drivers. Our agent is there after 0.74 s. A new base needs three starts until all is in place: the first makes the kernel file, the second and the third the list of fonts.

**10.14.6 and 10.13.6 with the same** [M, 29 December, 14:45 UTC, one ARM VM beside them, starts 4 to 6]: Terminal's window after 3.30 to 3.37 s (5.2 before) and 3.12 to 3.17 (5.5 before).

**The old recoveries with the same** [M, 29 December, 11:37 UTC, second and third start of each, other work beside]:

| Recovery | Shell in Terminal | The window with its text on the screen | Before |
|---|---|---|---|
| 10.9.5 | 2.2 and 1.9 s | 2.8 and 2.3 s | window after 4.4 to 4.6 s |
| 10.7.5 | 3.8 and 3.5 s | 4.1 and 3.9 s | window after 5.4 s |
| 10.11.6 | 5.5 and 5.4 s | 6.4 and 6.2 s | shell after 7 to 8 s |
| 10.12.6 (14:26 UTC, little other work) | 12.0 and 10.7 s | | shell after 19.6 to 21.5 s |

**All six without the half seconds** [M, 29 December, 16:50 UTC, second and third start of each, shell in Terminal]. With another VM beside them the same starts took 1 to 2.5 s longer an hour before:

| 10.7.5 | 10.8.5 | 10.9.5 | 10.10.5 | 10.11.6 | 10.12.6 |
|---|---|---|---|---|---|
| 2.67 and 2.45 s | 1.60 and 1.36 s | 2.03 and 1.84 s | 2.37 and 1.90 s | 3.26 and 2.90 s | 3.36 and 3.03 s |

10.13.6's window is there after 2.55 to 2.75 s now, 10.14.6's after 3.25 to 3.40 and 10.15.7's after 1.94 to 2.08 [M, with other VMs beside]. In 10.11.6 Terminal still wrote 68 KB to the serial line, a complaint about each font that the recovery lacks; that is our test's fault and is gone. It gave nothing that shows: 2.9 and 3.0 s [M].

In the first round after the cure, in 10.7.5, the shell itself came 0.8 s later than it did, though the window comes sooner; not explained. In 10.11.6 the bar of Apple's start picture stays on the screen below Terminal's window, and half of its time nobody works: all its programs together use some 2.5 s of processor time.

**All of 10.8.5 runs** on the M5 Max since 29 December [M]: Apple's installer puts it on a disk in the VM in 7 min 14 s. The third and fourth start have a shell in Terminal after 4.8 and 4.5 s, its prompt on the screen after 6.1 and all of the desktop after 6.9; the second still sets things up and needs 8.6. **All of 10.7.5 runs** the same way: 3 min 40 s for the installer, a shell in Terminal after 9.0 s at the second start and 4.6 and 5.1 at the next two. What the installers
wanted beyond its own files:

- A disk by GUID with Apple's EFI partition in front, or it says "OS X cannot start up from this disk" (`newdisk.pl`, then `diskutil partitionDisk`).
- The answers of the Mac's SMC. Without them `fontd` and `backupd` crash in a loop and `bless` never ends.
- Apple's Base System mounted under the name "Mac OS X Base System 1", from which one of its packages takes files. It attaches that itself, but under another name here.
- The same three drivers left out in the recovery itself, not only on the new disk: `ApplePolicyControl` ends in a panic there too.

**How the installers of 10.7.5 and 10.8.5 are built** (read on Linux). Apple offers both installers on its support pages (106383 and 106387), 4.7 and 4.4 GB. They hold 40 to 60 packages and a list with conditions in place of one package. So there Apple's own `installer`, which their recoveries have, puts them on the new disk. It starts by a hook that Apple left in `/etc/rc.install` for its own network installations: a script named `/etc/rc.cdrom.preWS` or `/etc/rc.cdrom.postWS`, before and after the window server. The same hook opens Terminal alone in the recoveries of 10.7.5 to 10.12.6, in place of the language window. The packages' signature is good; Apple's certificate on them ran out in 2019, so it's checked for the day it was made.

**10.6.8, as far as Apple's own servers go** (read on Linux, 29 December; its kernel run on the Mac since). Apple still offers the update from 10.6 to 10.6.8, 1.1 GB in 14 packages, each with a good signature. It holds 68,919 names and 2.9 GB: a 64-bit kernel, 148 drivers, `launchd`, `dyld`, `libSystem`, a shell, the window server. But an update leaves out what didn't change since 10.6.0, and among that are eight small libraries that everything rests on (`libmathCommon`, `libauditd`, `libbsm`, `libstdc++`, `libz` and others) and programs such as `ls` and `ps`. So a shell waits for a 10.6 disc; no other release's libraries go in. The kernel can be tried before, with a first program of ours (`./run.sh snow`). It takes its boot data in an older form, which the VMM writes for it. On the M5 Max it starts and gets to its search for drivers, 49 ms in, six of six times: "Unable to find driver for this platform: ACPI" [M]. Unlike the newer kernel files it comes without any, so the next step is to hand it Apple's drivers one by one, as Apple's own boot loader did. That waits for the discs. It's the oldest release with a 64-bit kernel: 10.4 and 10.5 have 32-bit ones only, which neither the VMM's way into the kernel nor the engine knows.

## The engine's options

All are environment variables of the VMM that begin with `UVM_VMM_ENGINE_`. A user needs only the first; the others are for tests, and each `=0` gives a way back should its part be at fault.

| Option | What it does |
|---|---|
| `KEPT=FILE` | Translations of the last start, read at the start and written at the end. The file holds translated code of the guest's system, so it stays on the Mac that made it |
| `ANYWHERE=0` | No common home for programs that lie elsewhere in each process: each address gets a copy |
| `MODELS=0`, `=check` | Kept translations aren't used; or each is made anew all the same and compared |
| `CODE=0` | The kept file brings models only, not the finished code of the last start |
| `TAGS=0`, `INSIDE=0` | Calls into another page go through the table, without comparing a tag; the monitor in the VM asks the host for each translation |
| `RESUME=0` | After a page fault a program goes on at a piece of its own, not in the middle of the one it was in |
| `DENSE=0` | Flags exact at each instruction that can fault, and no shorter forms |
| `SHARE=0` | Each process has translations of its own |
| `OWN_MB=N` | Little room for programs' own code, so that it's forgotten often |
| `GAP_MB=N` | So much room after the first two pieces of the code cache, so that code leads far |
| `TALLY=FILE`, `CENSUS=1` | What was counted; whose code was translated in each second. The tally makes each way into the monitor a little slower |
| `SAMPLES=FILE`, `PROFILE=FILE` | A thousand times a second where each processor is; 500 times with its callers |
| `TRACE=1`, `WHERE=1` | Each instruction that the engine hands back; where each processor was at the end |

## A crash after 128 MB of code

On 29 December, 11:41 UTC, first starts of all of 10.15.7 ended in the monitor, three of four, 3 to 5 s in. Only with one file of kept translations, the first that was over 128 MB. A branch of the processor reaches 128 MB. Each way out of a block ends in a trap, and what leads to the trap is up to 1 MB before it. When a trap was replaced by a way to new code, only the trap's own distance was checked and not that of the branch before it, so for new code between 128 and 129 MB away the branch came out on the other side, 128 MB below. Cured by one comparison (`translate.c`, `tr_lookup_tail`): six of six starts went well, two of them with the file that had failed [M].

Read in the same hour, never seen: two versions of one page of a program, as after a store to it, could each bring back a part of the same kept page. The parts lead to each other without asking, so one version could have run a piece of the other. Now all pieces of a kept page come back for one version, and the other gets new ones.

## A search that never ended

On 31 December Chess stopped a VM of all of 10.15.7 a second after it was opened, every time [M]: no line of the kernel, no picture, no timer. What each of our own threads did at that moment showed it: one processor searched for a program's beginning (`engine/anywhere.h`, `image_header`), the three others waited for the lock that it held. That search goes down from a page of code to the page with the program's header. Chess's engine lies in the first 128 KB of its address space, and nothing below it was taken for a header. After address 0 the search went on at the top of the 64-bit numbers and would have gone through all that the program has mapped 65,536 times. It ends at 0 now. Any program could have stopped its VM this way by putting code there, not the Mac. `engine/test/moved.c` runs a copy of its code there, and `away.c` has its memory there; both hung before the cure. Not tried with Chess itself yet.

### Two changes to Apple's Recovery that its own drivers ask for

| Where | Change | Why |
|---|---|---|
| 10.13, 10.14 | `mount -ur /` as the first thing that `rc.cdrom` does | The system's disk stays read-only there, so nothing gave it its name: to the kernel it was `root_device`. `X86PlatformPlugin`, the power driver, looks for the start disk by that name when `kextd` hands it its settings, finds none, and returns without handing back its hold on the top folder [reading, 10.14.6]. The kernel then waits for that hold for good when the VM shuts down. The mount changes nothing but the name. All 24 builds of 10.14 stayed on before; with it 10.14.6 ended 2 of 2 and 10.14.1 1 of 1 [M]. 10.15 has a disk that can be written and so its name; in 10.13 the driver above that one is left out |
| 10.13.2, 10.13.3 | the driver `pmtelemetry` isn't started | The kernel panicked soon after it began, "a freed zone element has been modified", in five of eight builds and at another place each time. The driver collects figures on the processor's power that a VM doesn't have. The file in these two releases is another than in 10.13.6 and 10.14.6, whose starts it doesn't harm. Without it 10.13.2 (17C88) drew its windows 3 of 3, before 0 of 2, and 10.13.3 (17D47) passed with all its apps [M]. That it writes past a list made for one core per chip is our guess: a VM with its four processors as one chip, which would prove it, doesn't get through the kernel's own count of dies |

## What is broken, to fix before this goes to master

Pedro's word of 28 December: move fast here, then fix everything before a merge.

- Chess in all of 10.15.7 is to be tried again on the Mac with the cure of "A search that never ended".
- One crash each of Safari (10.13.6, 17G10021) and Terminal (10.13.3), signal 11, in the run of 31 December, not seen again in 18 more starts of Terminal. The tests now write down where a crash is.
- 10.13.6's Recovery: Safari's second start in the same VM opens no window. It waits for the key of the session that its first start kept, in the keychain (`KeychainEncryptionProvider`) [M]. A test starts each app once.
- All of 10.15.7 shows "The disk you inserted was not readable by this computer" for the disk that carries a test's orders, and would for our agent's line disk too.
- `uvm-stubs`: a program that loads one of 96 missing libraries by name finds an empty one.
- `small` leaves out eleven services; which programs miss them isn't tested.
- 10.11.6's Recovery: one start of five on 29 December never got as far as Terminal. Its window server did not come up, and all processors were idle. Cause not known.
- In a new base of 10.13.6 to 10.15.7 one start, the one before the list of fonts is kept (`cached-2`, `linked-3`), never shows Terminal. It took 130 s, nearly all of it waiting for windows; now it waits 15 s for each. The starts after it show Terminal after 1.92 to 2.01 s [M]. It's always that one, with each core since -anywhere9, and no start of a finished base. It belongs into the making of the base.
- 10.11.6's and 10.12.6's Recovery: the bar of Apple's start picture stays on the screen beside Terminal's window.
- The list of fonts is made once for a base. Fonts that are added to the base later need a new one; nothing checks that yet.
- The engine with several processors: an instruction across two pages, of which another processor maps the second one just then, is handed back as "outside RAM" (`monitor.c`, after `HC_TRANSLATE`). Our side now has it tried again, where our interpreter doesn't know the instruction; before, that program died of an illegal instruction, seen once in 10.12.6. The engine itself now looks at `is_ram` there and goes again (`patches/kept.patch`), from the next build of it for the Mac on; our side's second try goes then.
- 10.8.5's Recovery: the language window (LCA) ends with signal 6 when it is opened after the start ("Could not write domain /Library/Preferences/.GlobalPreferences"). Apple starts it before all others; whether our one memory disk in place of its twelve is why isn't looked at yet.
- One first start on a new disk took 36 s and not 10; not explained.
- The step `linked`'s kernel file holds the drivers of a 10.15.7 start with our devices only.
- 10.9.5 and older need 5 s more to a single-user shell: Apple's own wait there, see above. A usual start doesn't have it.
- Windows are tried in 10.15.7 and, with Terminal alone, in the recoveries of 10.8.5 to 10.14.6.
- 10.15.7's recovery still runs from a disk that can be written, by which programs may take it for a full macOS. None did so far.
- The installed 10.7.5 and 10.8.5 have three drivers' lists of what they fit renamed on their disk (`install-old.sh`), so no Bluetooth there.
- The full system's test starts run with fixed addresses for programs (`UVM_VMM_FIXED_ADDRESSES`), as all quick starts here do: faster, and less protection inside the VM. They also set the flag that Apple's own test systems have (0x10); what else follows it isn't known.

- The whole systems that `run.sh` makes lie on HFS+, also 10.14 and 10.15, which Apple puts on APFS, from 10.15 on in two volumes; Apple's updates of these two refuse HFS+. `tests/tests.sh` makes them on APFS with Apple's own installer: 10.15.7 in under 8 minutes on 30 December, and it starts from there [M]. The speed figures of all of 10.15.7 are still from HFS+.
- In that 10.15.7 macOS refused a page each of Terminal, `CommCenter`, `sharingd` and `CoreServicesUIAgent` ("rejecting invalid page"), others in each start, though the files were fine. A fault of our engine is found and cured on Linux that fits: with several processors a store of 4 or 8 bytes across two pages, of which the second had been a page table, could land whole at the start of the second page (`engine/marks.h`, `pt_quiet`, since eb556054, 29 December 20:30 UTC; `engine/test/across-pages.c`: 86 of 4,000 wrong before, 0 after). Not tried on the Mac yet. **Results of Intel versions from Boot Test 0.0.62 to 0.0.65, and from our own tries between 29 December 20:30 UTC and that cure, can hold failures that come from this and from nothing else**; 0.0.66 is the first with the cure. The 10.14.6 shutdown and other rare things seen since that commit should be tried again with it.
- None of the 82 whole systems that are made of an older one and Apple's updates has started yet.

## What separates the guest from the Mac

Pedro, 29 December 2026: everything has to be able to run in a real VM, for a stronger separation. That is how it is today, with every option below.

| What | Where it runs |
|---|---|
| The guest's code, kernel and programs | Only as translated code, in a VM of Apple's Hypervisor, with a user program's rights inside that VM |
| The engine's monitor: page tables, exceptions, system calls | In the same VM, with a kernel's rights there and none on the Mac |
| The translator | **In our program on the Mac.** It reads the guest's bytes and writes the translation into the VM's memory. It never runs what it wrote |
| Single instructions that the engine hands back, such as those for devices | Worked out by our program on the Mac, one by one, as data |
| Disk, network, screen, keyboard, clock, keys | Our program on the Mac, as with any VM. The disk is a file, the network a program beside it, and the guest sees nothing else of the Mac |

So a guest that wants to get out has to find a fault in our program: in a device, as in every VM, or in the translator, which a VM on an Intel Mac doesn't have. Our program has the rights of the user who starts it; a sandbox of its own is not built yet and would be the next wall.

| Option | What gets weaker |
|---|---|
| Fixed addresses (`uvm.aslr=0`, `UVM_VMM_FIXED_ADDRESSES`) | Inside the VM only: a fault in a guest's program is easier to use |
| One translation for all processes (default) | Inside the VM only: processes share the translated bytes of pages that they share anyway. A process can't write to them, and an entry gets into its table only by its own page tables |
| Translations kept between starts (a file on the Mac) | The guest's bytes are compared before each use, so a wrong file can't pass for a right one as long as only our program writes it. Whoever may write to that file could run code in the VM, not on the Mac |
| Long stretches of guest code under Rosetta, in a process on the Mac | **Would leave the VM.** Doesn't exist; if a trial shows that it pays, it will be off unless asked for |

## Shared with the Apple silicon monitor

`arm64-boot-test/src` starts arm64 guests and has its own devices. Worth sharing: signing and entitlement, the app and window side, vsock to the agent, the experiment helper on Pedro's Mac, and the knowledge about `EnTSO`.
Not worth it now: disks and network, since the Intel VMM brings tested ones. Both use Hypervisor.framework, which allows one VM per process, so they stay two programs behind one `uvm` command.

## Risks, and when we'd drop it

| Risk | What we do | We stop or change course when |
|---|---|---|
| The engine has been public for six weeks and changes fast. One speed-up of December was taken back after it froze an app | Pin a commit, run its tests at each update | Two updates in a row break our guests |
| It needs a real Apple silicon Mac for each test | Everything else on Linux; short, unattended runs on Pedro's Mac | |
| Handed-back instructions turn out to be many | The first run counts them | More than about 1,000 a second in normal work, and no patch helps |
| Too slow | Measured against Rosetta on the same Mac | Under half of Rosetta's speed for computing, or more than 10 s to the first command, after translations are kept |
| Memory: up to 750 MB of translated code and several hundred MB of tables beside the guest | It shrinks both on Macs with little memory | |
| Upstream stops | MIT lets us go on with our pinned copy | |

What we'd do instead: QEMU as a slow way for old releases, and an arm64 guest with Rosetta for Intel programs.

## Order of work

1. **Devices on arm64:** done on Linux.
2. **The interpreter:** done, checked against an Intel processor.
3. **First look on Pedro's Mac:** done, below.
4. **The backend:** our own small kernels and 10.9.5's and 15.6's from public source are done on Linux. Next is [`intel-guests/second-try`](../../intel-guests/second-try) on his Mac: the same, then Apple's recovery of 10.15.7.
   It comes before 10.9.5 because its files come from a server that needs no question to Apple's recovery service, and before 11 because its kernel and drivers are still one file.
   **10.9.5, 10.10.5, 10.11.6 and 10.12.6** come from Apple's recovery service, the one that a Mac's own firmware asks (osrecovery.apple.com, files from oscdn.apple.com without https). Pedro has allowed both on 28 December. No serial number is needed: the service goes by the board and the model's code, the rest of the number may be zeros. With zeros only it gives the newest system for that board. On Linux all four were fetched, Apple's signature checked and the files taken apart [M]: 13F34, 14F27, 15G31 and 16G29. Their kernels and drivers hold no instruction that the engine or our interpreter doesn't know, but for one place in 10.11.6 that looks like data [M]. On his M5 Max 10.12.6 and 10.11.6 start to a shell and answer after 1.1 to 2.2 s, one start each with two models of processor [M]; 10.10.5 answers after 1.2 to 1.5 s. 10.9.5 takes 6.1 s: its launchd, older than the one since 10.10, stands still for 5.0 s after its first lines, for a reason that we haven't looked for yet.
5. **Kept translations:** done on Linux for the kernel and shared libraries. Then 10.9.5, 10.14, 11, 13 and 26, then the window.

## The first try on Pedro's Mac

Done on 27 December 2026: M5 Max, macOS 26.7.2, in the sandbox for experiments, with the public right for VMs and no setting changed. Programs and source: [`intel-guests/first-try`](../../intel-guests/first-try).

**The engine runs there, and computes about as fast as Rosetta.** Over nine small jobs it took 1.09 times as long as Rosetta, 1.04 times without the copying job. Native code was 1.28 times as fast as Rosetta. Better of two rounds, in ns [M]:

| Job | Native | Rosetta | Engine | Engine to Rosetta |
|---|---|---|---|---|
| integer round | 2.61 | 3.51 | 2.62 | 0.75 |
| double precision step | 5.56 | 7.32 | 7.06 | 0.96 |
| atomic add | 1.53 | 1.53 | 1.53 | 1.00 |
| vector step | 0.76 | 1.18 | 1.19 | 1.01 |
| byte loop with stores | 0.50 | 0.89 | 0.92 | 1.03 |
| random load, 16 MB | 10.4 | 12.2 | 14.1 | 1.16 |
| indirect call | 0.49 | 1.09 | 1.37 | 1.25 |
| function call | 0.41 | 0.56 | 0.70 | 1.25 |
| copy, per KB | 14.1 | 8.0 | 12.6 | 1.58 |
| new code, an instruction, first run | | 109 | 61 | 0.56 |
| the same, third run | | 0.40 | 0.38 | 0.95 |

These are programs of one processor without a system under them. They say nothing yet about page faults, system calls and starting programs in a real guest.

| Question | Answer [M] |
|---|---|
| The engine's test kernel, 1 processor | All checks pass, also through the C interface that we would use |
| 4 processors | All but one check pass, see below |
| A page fault in the guest | 1.0 µs with a fresh page, 0.4 µs to make one writable |
| Into the kernel and back | 0.15 µs |
| A device access through our program | 0.85 µs, a port 0.8 µs. Inside the VM, the interrupt controller: 0.1 µs |
| Interrupt from one processor to another | 6 µs, 9 µs when that one sleeps |
| `EnTSO`, Intel's memory order | A VM may set it, from outside and by itself |
| `EnAPFLG`, `EnAFP`, `EnPRSV` | Refused from outside, ignored from inside; the two registers that go with them are blocked. The processor's own floating point bits in Intel's way (`FPCR`) work |
| One stop of a program under Rosetta | 15.7 to 18.5 µs as a signal, 21 to 24 µs through another thread; natively 2.1 and 7.4. [Option 2](rosetta-options.md) needed less than 5 |

**Intel's memory order holds.** With `EnTSO` off, a second program saw two stores in the wrong order 1.48 million times in 3 million reads; with it on, never, on 2 and on 4 processors [M].

**The one failed check is luck.** "Store buffering never seen" asks for the one swap of two memory accesses that Intel's processors do allow, as proof that the test looks closely enough. It turned up 0 or 1 times in 400,000 rounds, with the order on or off: its waits were set on another Mac.
So the zeros of the four checks that share these waits (with `mfence`, with `xchg`, load buffering, two plus two writes) prove little here. Setting the waits for the M5 is a small job for later, before the first real guest with several processors.

## The other way around, later

Apple silicon macOS on an Intel Mac would use the same shape mirrored: translated ARM code inside an Intel VM, with Intel's own page tables, as the research system Captive did.
Memory order is no problem in that direction, since Intel's is the stricter one. The hard parts: we know of no engine that we could take, macOS 27's kernel expects Apple's own registers and signed pointers, and 31 ARM registers don't fit into Intel's 16.
QEMU does it today at about a ninth of native speed ([our measurements](../research/other-processor.md)). We come back to it when the first direction works.

## Thanks

For [credits.md](../credits.md), new since the research: Aurora Linux and Aurora Silicon (GPL-2.0, read), Apple's XNU source once more, tmc's generated bindings (MIT, read), Dougall Johnson, Koh M. Nakagawa, threedots.ovh, arianvp, khronokernel.
