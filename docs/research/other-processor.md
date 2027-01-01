# macOS of the other processor: Intel macOS on Apple silicon, Apple silicon macOS on Intel

Research of 26 December 2026. **Measured** means our own run, and **our guess** a conclusion of ours that nothing has tested yet. Everything else is what the linked source says.

## Recommendation

| | OS X Mavericks (Intel) on Apple silicon | macOS 27 (Apple silicon) on an Intel Mac |
|---|---|---|
| Can it be done? | **Yes, and fast enough to use** | **Yes, but slowly** |
| Has someone done it? | Yes: Virtual Intel Mac runs 10.4 to 26 | Yes: macOS 27.2.1 in QEMU on a PC, about 2 minutes to a login |
| Way to go | Our own Intel VMM with the open Hybrid Hypervisor engine (MIT) as its processor | QEMU as a separate program, with the loader from our Apple silicon work |
| Speed to expect | Roughly half of the Mac's own speed in plain computing, much less when many programs start (our guess, from others' and our figures) | About a tenth (measured on Linux, not with macOS) |
| Parts of several macOS releases mixed? | No | No |
| Worth doing? | Yes, after the current work | As a test option only. A faster translator is a large project of its own |

**Rosetta can't run either kernel.** It translates Intel programs, not kernels, and only from Intel to ARM, so it never helps the second direction. Apple also ends it as a general tool after macOS 27. One thing of
it is useful: the switch in Apple's processors that gives Intel's memory order. Apple's public Hypervisor framework offers that switch to any VM.

**Stay away from "native" macOS 27 on Intel.** Hao, Liberator and Anathema's Intel path all put macOS 26 drivers and boot files into macOS 27, which is the mix of releases that you don't want.

**First experiment, done:** the kernel of OS X 10.9.5, built from Apple's public source, starts on GitHub's arm64 Linux machines, 10 of 10 times, in 0.9 s to our first program. The next one is to build our Intel VMM's
devices for arm64 and run their tests on the same free machines. No Mac is needed until the engine goes in.

## How Rosetta 2 works

| Part | What it does | Source |
|---|---|---|
| `oahd`, `oahd-helper` | Translate a whole program before it first runs, and keep the result as an ARM file under `/var/db/oah`, found by a hash of path and contents | Reverse-engineered: [Project Champollion, part 1](https://ffri.github.io/ProjectChampollion/part1/) |
| `runtime` | Is mapped into each Intel process. It connects translated pieces, looks up jump targets, and translates code that a program makes while it runs | Same, and [part 2](https://ffri.github.io/ProjectChampollion/part2/) |
| Translated library cache | Apple's system libraries come translated already | Part 2 |
| One to one | Each Intel instruction becomes one or a few ARM ones, each Intel register has a fixed ARM one, and calls and returns stay calls and returns, so the processor predicts them | [Dougall Johnson](https://dougallj.wordpress.com/2022/11/09/why-is-rosetta-2-fast/) |
| Help from the processor | Intel's memory order (TSO), Intel's rounding details, and two odd flags of Intel's additions, each behind a switch | Same |
| Linux version | One program that runs Intel programs in an ARM Linux VM. It checks that it runs under Apple's Virtualization framework and refuses otherwise | [Lima](https://lima-vm.io/docs/config/multi-arch/), [libkrun study](https://tnk4on.github.io/libkrun-rosetta/) |

**What it leaves out.** [Apple's documentation](https://developer.apple.com/documentation/apple-silicon/about-the-rosetta-translation-environment.md) says that it doesn't translate kernel extensions, nor apps that virtualize Intel computers.
It also says that Rosetta stays a general tool through macOS 27, and that afterwards only a part remains, for older games.

### Could it run a kernel anyway?

Our guess is no, for these reasons:

1. **A kernel needs what programs never use:** page tables, interrupts, segment tables, device registers. None of the studies that we read mentions these in Rosetta.
2. **A kernel lives at addresses that a Mac program can't have.** Intel kernels sit in the upper half of the address space, which belongs to the Mac's own kernel. Inside a VM of our own we could map them, but then we would have to
   replace the whole environment that Rosetta expects.
3. **It works per file and per process.** A kernel changes page tables many times a second, and Rosetta has no idea of that.
4. **The licence.** Apple's [macOS licence](https://www.apple.com/legal/sla/docs/macOS27.pdf) (2N) forbids reverse engineering and changing it, and the Linux version's check would have to be defeated.
5. **It ends.** Work on it would be lost with macOS 28.

**What we can take:** the design ideas above, and the memory order switch. Our Apple silicon work has already measured the switch in a VM: 0 of 2,000,000 rounds out of order with it, 35,045 without
([rosetta.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/master/docs/apple-silicon/rosetta.md)). It needs macOS 15 or newer.

Running Intel *programs* inside an arm64 macOS VM is another matter. There Rosetta is the right tool, and the Apple silicon work is trying it.

## Intel macOS on Apple silicon

### What exists

| Project | What it is | Whole system? | Speed, as others measured it | Licence |
|---|---|---|---|---|
| [Virtual Intel Mac](https://github.com/nfzerox/VirtualIntelMacOnAppleSilicon) with Hybrid Hypervisor, invented by Sam Henri Gold | Mac app: QEMU, plus an engine that runs the translated code inside a VM of Apple's Hypervisor framework | Yes, macOS 10.4 to 26, Mavericks named | Its page: on an M4 about a 13-inch MacBook Pro of 2020 | MIT for the engine, QEMU's GPL for the rest |
| [lima-hybrid-hypervisor](https://github.com/lima-vm/lima-hybrid-hypervisor) | The same engine for Linux VMs | Yes | M4 Max against plain QEMU: compiling 8.9 times as fast, computing 4.8, start 2.1, starting programs 1.9, one encryption test 0.35 (slower) | Apache-2.0, its QEMU patches GPL-2.0-or-later |
| [QEMU](https://www.qemu.org) alone, [UTM](https://github.com/utmapp/UTM) | Translates everything in software | Yes | [2021](https://khronokernel.com/apple/silicon/2021/01/17/QEMU-AS.html): 8 to 17 minutes to Catalina's recovery, "unusable" | GPL-2.0, Apache-2.0 |
| [FEX](https://fex-emu.com/), [Box64](https://github.com/ptitSeb/box64) | Translate Intel Linux programs | **No, programs only** | Box64 1.7 times slower than native (measured, below) | MIT |
| Apple's Rosetta | Translates Intel programs | **No** | | Closed |

FEX and Box64 would need everything around them that makes a computer: page tables, interrupts, processor modes. That is most of the work, and the engine above has it already.

### How the engine works, and why it fits our VMM

Read in [its source](https://raw.githubusercontent.com/nfzerox/VirtualIntelMacOnAppleSilicon/main/Source/HybridHypervisor/Sources/Engine/Engine.swift) and Lima's page:

- **It runs translated code inside a small VM.** A tiny monitor there handles page faults, system calls and page table changes without leaving the VM. The Mac's own memory hardware does the address lookups that QEMU does in software.
- **It uses the memory order switch,** so ordinary reads and writes need no extra instructions.
- **It is Swift and C,** and has an interface (`EngineMachine`) through which another program supplies the devices, ports, timers and interrupts. Our Intel VMM has exactly those.
- **Limits:** macOS 15 or newer, 8 processors and less than 32 GB of memory in Lima's version. It starts in 64-bit mode and has no 16-bit mode. Lima's version of November hands AVX instructions back to QEMU. Mavericks needs none, but macOS 13 and
  newer may, so newer guests have to be tested one by one.

Our Intel VMM chooses its processor through one table of functions, which already has two versions, for Macs and for Linux. The engine would be the third:

| Piece | State |
|---|---|
| Devices, direct kernel start, first program, network, folders | In `vmm/`. They start Apple's own 10.9.5 on Intel Macs today, first command after about 5 s on GitHub's |
| The same code on arm64 | **Checked:** all 71 files pass the compiler's checks for arm64 once two small headers lose their Intel assembly. Not linked or run |
| Kernel's first steps, in 32-bit mode, and the other processors' first steps, in 16-bit mode | Needed: a small interpreter of our own, or setting the state after those steps directly |
| Translation | The engine, MIT, kept as its own part under its licence |

This keeps QEMU out of our product, so no GPL code comes in. The guest stays an unchanged single macOS release: Virtual Intel Mac's graphics parts, which bring Big Sur's drivers into older releases, are the one thing we should *not* take.

**Expected speed (our guess):** Lima's figures times our own measurement of QEMU put plain computing at half of native speed or better. Starting programs stays about three times slower. The two figures come from different processors, so we should measure before promising anything, a start time above all.

## Apple silicon macOS on Intel

### What exists

| Project | How far it got | Speed | Licence | Mixes releases? |
|---|---|---|---|---|
| [steelbrain's experiment](https://github.com/steelbrain/experiment-macOS-arm64-on-linux-x86): QEMU, the Ambrosia loader and reims-vgpu | macOS 27.0.1 and 27.2.1 with graphics on a Linux PC | SSH after 116 and 124 s on a Ryzen 7 8745H, 4 processors | None stated there; QEMU GPL-2.0, Ambrosia and reims-vgpu GPL/LGPL | No |
| [Rootstock](https://github.com/steelbrain/rootstock), read on 29 December 2026 | macOS 14, 15, 26 and 27 to the desktop, in a KVM virtual machine with its own translator and monitor inside, on Intel and AMD | SSH answers after 13 to 15.5 s (macOS 26.6.2, Zen 4), QEMU alone 73 to 80 s. Ten programs in a Linux VM at 58 to 108 % of the host's own speed, 80 % in the middle (its author's figures) | GPL-2.0-or-later or LGPL-3.0-or-later | No |
| [Stela](https://kextcache.com/stela-apple-silicon-macos-x86-pc/): own translator that starts from a USB stick | Some users reached macOS 27's desktop | "Slow"; no figures | GPL. **Its author withdrew it on 22 November 2026** | No |
| [Anathema](https://github.com/miguelo96/anathema), ARM path: own translator in Rust | Kernel and disk, stops at `launchd` | Slow, takes minutes to that point | MIT, one file GPL | No |
| [LosOS's QEMU patches](https://github.com/losos-project/desktop/pull/272) | An M1 processor model with Apple's pointer signatures. macOS itself not tried | | Not checked | No |
| [Cylance's guide](https://github.com/cylance/macos-arm64-emulation) | A shell on macOS 11's kernel | | None stated | No |
| Our Apple silicon loader under QEMU | Apple's 27.3.1 kernel, our first program, commands answered. So far only on an ARM Mac, where QEMU emulates the same machine | Not timed | Ours | No |
| [Hao](https://github.com/lythka/hao-patcher), [Liberator](https://github.com/nullmoth/liberator), Anathema's Intel path | Hao and Liberator: macOS 27's desktop on real Intel hardware. Anathema: Apple's recovery, in QEMU | Hao's ARM-only programs: a half to a third of native | MIT; PolyForm Noncommercial; MIT | **Yes: macOS 26 drivers in macOS 27** |

### What Apple's side needs

- **The VM version of the kernel is the easy one.** It avoids Apple's private page protection and its secure monitor, and expects ordinary parts: an ARM interrupt controller, a serial port, virtio devices.
- **Start chain:** Apple's firmware and iBoot aren't needed. Both Ambrosia and our loader enter the kernel directly.
- **Pointer signatures:** the kernel asks the VMM for its keys through private calls. Our loader makes the kernel go on without an answer. An own VMM on Intel could answer them.
- **Signatures cost time in emulation.** Without QEMU's fast setting a function call took 687 ns instead of 47 (measured). Any run must use `pauth-impdef=on`, the [default in newer QEMU](https://patchew.org/QEMU/20241219183211.3493974-1-pierrick.bouvier@linaro.org).
- **Graphics:** Apple's virtual card needs reims-vgpu (GPL/LGPL, a separate program) or work of our own.

### Making it faster

[Captive](https://www.usenix.org/conference/atc19/presentation/spink) (2019) did for this direction what the Hybrid Hypervisor does for the other: 64-bit ARM systems on Intel processors, with the translator inside a VM. It ran 2.2 times as fast as
QEMU for whole numbers and 6.5 times for floating point. So we guessed that a translator of our own could bring macOS 27 from about a tenth to perhaps a quarter of native speed. **That was too low:** Rootstock, by the same idea, is at about 80 % for programs and 5 times QEMU's speed for a start (table above). Intel's memory order is stricter than ARM's, so that part comes free.
It is still a large project, and Intel Macs are going: macOS 26 is their last release, and GitHub's Intel Macs end in August 2027.

## The three nullmoth repositories

All read only, nothing run. The parts that matter to us are under PolyForm Noncommercial 1.0.0, which doesn't fit an Apache-2.0 project, so we can learn from them but copy nothing.

| Repository | What it does | Changes to the system | Use for us |
|---|---|---|---|
| [nvidia-macos-driver](https://github.com/nullmoth/nvidia-macos-driver) | Metal on NVIDIA cards for macOS 15 and 26 on Intel, by turning Apple's shaders into Vulkan's | Own drivers, lowered protection, code signing checks off | None for this goal. Later perhaps ideas for a virtual graphics card. Its translator is LGPL-3.0-or-later, its Mesa changes MIT |
| [liberator](https://github.com/nullmoth/liberator) | Puts macOS 27 on Intel PCs and Macs | **Links macOS 26 drivers into macOS 27** and turns signing checks off. ARM-only programs go through a translator | Confirms that macOS 27 on Intel without emulation needs the mix you don't want |
| [daisy](https://github.com/nullmoth/daisy) | Rewrites Windows and 32-bit Mac programs as 64-bit Mac apps, ahead of time | None mentioned | None for whole systems. It shows that old 32-bit Mac programs could run on newer macOS without a VM |

## Our small proof on Linux

Code: [`vmm/cross`](../../vmm/cross), workflow `cross-arch.yml`, [run 52009420263](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/52009420263), QEMU 8.2.2. No Mac, and nothing of Apple's but kernels built from its public source.

**Darwin's Intel kernels up to our first program,** medians of 5 starts, milliseconds:

| Kernel | Processors | arm64 machine, translated | Intel machine, translated | Intel machine, KVM |
|---|---|---|---|---|
| OS X 10.9.5 | 1 | **876** | 601 | 305 |
| OS X 10.9.5 | 4 | **910** | 645 | 336 |
| macOS 15.6 | 1 | 1420 | 966 | 403 |
| macOS 15.6 | 4 | 1504 | 1045 | 424 |

All 60 starts were good. These kernels have no Apple drivers, disk or `launchd`, so this shows that the processor side works, not how long Mavericks takes.

**How much slower than native,** Linux guests, medians of 3 rounds. "Computing" is the geometric mean of nine small jobs:

| | Computing | System call | Page fault | Start and end a process |
|---|---|---|---|---|
| Intel VM on arm64, QEMU | 9.0 | 5.7 | 19 | 6.3 |
| ARM VM on Intel, QEMU | 8.5 | 27 | 17 | 11 |
| ARM VM on Intel, slow signatures | not summed up | 111 | 126 | 87 |
| Intel programs on arm64, QEMU | 4.0 | 1.8 | 1.0 | 1.3 |
| Intel programs on arm64, Box64 | 1.7 | 1.1 | 1.0 | 2.2 |
| Intel VM on Intel, KVM | 1.0 | 0.8 | 1.0 | 0.6 |

- **Whole systems lose most on memory:** page faults cost 17 to 19 times as much, while a translated program alone pays nothing extra. That is the part that an engine with real page tables wins back.
- **A better translator matters as much:** Box64 computes more than twice as fast as QEMU on the same machine.
- **Caution:** one round of machines, small jobs. One job, a byte loop, came out anywhere from 5 to 75 ns in the ARM VM for a reason we didn't look for. GitHub's arm64 machines have no KVM, so a VM-based engine can't be tried there.

## Order of work

**Intel macOS on Apple silicon**

1. Build our VMM's devices for arm64 and run their existing tests on GitHub's arm64 Linux machines. No Mac.
2. Add a small interpreter for the kernel's first 16- and 32-bit steps, tested on Linux against the real processor through KVM. No Mac.
3. Put the engine in as the third processor and start our own 10.9.5 kernel. This needs an Apple silicon Mac, so yours, since GitHub's can't run VMs.
4. Start Apple's 10.9.5 recovery system, then the later releases one by one.
5. Compare with Virtual Intel Mac on the same Mac, so we know whether ours is worth keeping.

**Apple silicon macOS on Intel**

1. Build Apple's public arm64 kernel for VMs with our stand-ins, and start it with our loader in QEMU on an Intel Linux machine. No Mac.
2. Once that works, one start of macOS 27's recovery system on a GitHub Intel Mac, to get a real time.
3. Offer it in `uvm` as a slow option through the QEMU backend that exists, if the time is bearable. Decide about a translator of our own only then.

## Licences and limits

- **Apple's macOS 27 licence** allows macOS only on Apple computers (2J), and up to two more copies in VMs on a Mac that already runs macOS, older or newer releases, for development, testing and personal use (2B iii). So both directions look
  possible on a Mac, and neither on a PC. This is our reading, not legal advice. Mavericks has a licence of its own, which we haven't read.
- **For the same reason** none of our Linux tests may start Apple's own kernels or systems.
- **QEMU stays a separate program** that the user runs, never linked into ours.

## Not checked

- GitHub limited how often its pages could be read. We read the engine's main source file and both projects' descriptions through a reader that summarizes, but not its other files or its latest changes. Read them in full before building on it.
- Nobody published a start time for Mavericks on Apple silicon that we could find.
- We ran none of these projects.

## Thanks

New to our list of sources: Virtual Intel Mac (nfzerox) and Hybrid Hypervisor (Sam Henri Gold), lima-hybrid-hypervisor (Lima), Project Champollion (Koh M. Nakagawa, FFRI), Dougall Johnson's article on Rosetta 2, the libkrun study by tnk4on,
steelbrain's experiment, Stela (Tyler Smith), Anathema (summythq and miguelo96), LosOS (dasmatus), Hao (lythka), the nullmoth projects, Captive (Tom Spink, Harry Wagstaff, Björn Franke), FEX, Box64 (ptitSeb), khronokernel, KextCache,
and [ujmix](https://www.ujmix.com/macos-27-on-intel/) for its overview.
