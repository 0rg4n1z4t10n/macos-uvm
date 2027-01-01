# 17. Intel macOS on an Apple silicon Mac

26 to 28 December 2026. The owner's goal: Mavericks, macOS 10.9, on Apple silicon. Figures are *reports* unless marked, all from the owner's M5 Max. Notes: [other-processor-01 to 04](../notes/other-processor-01-research.md) and the eight that begin with [2026-12-28](../notes/2026-12-28-apples-kernel-on-apple-silicon.md).

## What can run Intel code in a VM

| Way | Verdict |
|---|---|
| Rosetta | Runs programs, never a kernel. A stop of a VM under it costs 16 to 24 µs; a monitor around it could have afforded 5 |
| Apple's hidden setting for a processor emulator, in Virtualization.framework since macOS 26 | Looks for a file named `runtime_system_arm`, which Apple ships in none of the five systems we searched |
| QEMU | Works, about a tenth of the Mac's own speed by its users' figures |
| **An open engine, Hybrid Hypervisor by Sam Henri Gold, MIT licence** | Translates the guest's Intel code inside an ARM VM. With the devices of our own Intel VMM around it: this chapter |

The other direction, macOS 27 on an Intel Mac, was only read about. The one open way is QEMU.

**What the M5 gives:** a VM may have Intel's strict order of memory accesses. That needed a proof. With the order switched on, a test found 0 swapped reads in 3 million, with it off 1.48 million.

## From test kernels to Apple's own

- 27 December, 23:43: the engine's test kernels run on the M5 Max at the first try, 1.09 times Rosetta's time over nine small jobs.
- 28 December, 03:37: **our own builds of the 10.9.5 and 15.6 kernels** start on it with our VMM's devices, on a Linux machine that emulates an ARM processor. No Mac was needed.
- 04:49: **Apple's Intel recovery of 10.15.7** answers commands on the M5 Max, 4 of 4 starts, first answer after 1.17 to 1.35 s, *log*. Much of that is the serial port taking one typed letter every 17 ms.
- 06:18: with our agent, the first command after 0.49 to 0.61 s, 4 of 4, *log* (`agent-build-2/summary.txt`); 0.53 to 0.66 s in the round before.
- Around 17:00: **10.9.5, 10.10.5, 10.11.6 and 10.12.6** reach a shell too, in 1.1 to 2.2 s. Apple's recovery service still hands them out, and needs no serial number for it. Mavericks runs, without a window so far.

Before the first start on the Mac a script had asked the engine about every instruction in every program of three recoveries, 8 million for one kernel with its drivers. What it didn't know were 24 to 72, among them old functions of the floating point unit that we then wrote and compared with an Intel processor on 9 million cases.

**A processor that says no.** With a Coffee Lake's model number `launchd` stopped at an AVX instruction, though we had told the guest that its processor has no AVX. macOS goes by the model.

## Speed

Twelve small jobs in the VM, best of five, against the same Intel program under Rosetta, *log* (`speed-2.txt`):

| Job | VM's time, Rosetta = 1 |
|---|---|
| Integers | 0.96 |
| Following pointers | 0.98 |
| Floating point | 1.06 |
| Branches | 1.07 |
| Sorting | 1.12 |
| System calls | 1.19 |
| A process that ends at once | 0.86 (1.52 before) |
| New memory | 2.62 |
| Starting a program | 2.09 |

Copying, files and hand-overs looked faster than Rosetta, but the sandbox slows those on the Mac's side, so they aren't quoted.

- **Kept translations.** The first start of 10.9.5's kernel translates 11,452 pieces of code, the second 389, since the file of the last start is offered to the engine, which checks each piece itself.
- **One line.** The engine found a piece by its address and its process, and added the process where the next step cut it off. Two processes in turns threw each other's pieces out. That was the 1.52.
- **An option that did nothing.** Programs at fixed addresses, by changing two small functions of the kernel, worked in the kernel that we build and not in Apple's. Apple's optimizer had copied the functions into their callers; the changed ones were there, and nobody called them. macOS has the same thing as a setting for debuggers, without any change to the kernel.

**A real build is another matter.** Apple's own compiler in 10.15.7, a piece of uvm, seconds:

| | One at a time | Four at once |
|---|---|---|
| Rosetta | 2.5, *log* | 0.7, *log* |
| First try | 9.8 | 7.0 |
| Programs at fixed addresses | 5.7 | 6.6 |
| Translations shared by all processes | 5.5 | 3.8 to 4.1 |

A compiler runs a lot of code a few times and ends. Rosetta has translated it on disk once for all; our engine does it again for each process.

## The two keys

10.15 and older hold a driver of Apple's that asks the Mac's system controller, the SMC, for two values, and stops the system if there are none. A shell comes up before that, a window doesn't: the VM ended after 25 s.

**A guess written as a fact.** Our page said that an Apple silicon Mac has no such values. Nobody had looked. Our VMM had asked from inside a sandbox that lets no program near the SMC, and would have failed the same way on a Mac that has them. The owner knew better, or so it seemed: Apple silicon Macs hold both. In 2022 they had sent QEMU a patch that asks the Mac's own controller.

What followed, 28 December, 14:20 to 15:14:

1. A small program for the owner to run asked the controller. Answer: no such key, twice.
2. The owner showed the output of Asahi Linux's m1n1 on an Apple silicon Mac, with both keys read. It reads without asking first what the key looks like. So the program learned to do that too. The M5: no such key.
3. The owner didn't believe it: perhaps macOS blocks the question. We read Apple's driver in the kernel of that Mac. It lets the question through and passes the answer back.
4. The third version asked with a control: a key that every Mac has, one that we made up, and the two. The first came back. The two were answered like the made-up one. The controller's list of its 3,796 keys names none that begins with OSK.

So the guess had been right about this Mac and wrong as a reason. The fourth step should have been the first: a "no" means little until one has seen a "yes" and a certain "no" beside it. What m1n1 saw on the other Mac is unexplained.

**The rule now:** the VM asks the Mac it runs on, on every Mac. If that gives nothing, its user names a file with the values. They come from the Mac or from its owner, and never from this project, its logs or its releases.

## From 125 seconds to 7

With the owner's file 10.15.7 showed its first window at 14:59, after 125 s.

![The first window of an Intel macOS on the M5 Max](../pictures/22-intel-catalina-first-window.png)

*The first window of an Intel macOS on the M5 Max*

We had a list of things to make faster in the engine. The log said that the language window's program waited 30 s for a Bluetooth controller, three times. A VM has neither keyboard, nor mouse, nor Bluetooth, and Apple waits so that one can pair them. It would have taken those 90 s on any Mac.

| What changed | Terminal's window after |
|---|---|
| Apple's own way, a language set beforehand | 111 s, to the Utilities |
| Our agent opens Terminal, Apple's installer isn't started | 35.6 s |
| Without 25 small RAM disks, with the driver list made once by Apple's tool | 15.5 s |
| A power driver that no longer waits 5 s for another | 8.5 and 8.8 s |
| Eleven services less that no window asks for | 7.8 and 7.9 s |
| The drivers linked into the kernel file by Apple's tool | **7.0 s** |

![Terminal beside Apple's Utilities: 10.15.7](../pictures/23-intel-catalina-shell.png)

*Terminal beside Apple's Utilities: 10.15.7*

Hardly any of it touched the engine. The first cure that we wrote down was wrong: the program's text names `lca_has_keyboard` and `lca_has_mouse`, and we had read the words and not what is done with them. Both are looked up after the wait.

**The step that made it slower.** These recoveries have no cache of the system's libraries, so each program links hundreds of files itself. Apple's tool for making the cache is on the disk. After a list of files, and empty stand-ins for 96 missing libraries, it made one, 541 libraries. Terminal took 10.0 s with it. A file that is still on the disk goes before the cache, so nobody used it. The first figures had looked like a gain, because they counted from the moment that our test began to wait. A day later the recoveries did start with such a cache.

## What came next

Windows in 10.7.5 to 10.14.6, whole systems, and builds as quick as Rosetta's: [chapter 19](19-intel-as-fast-as-rosetta.md).

## Open

- Intel macOS 11 and later in this VM. They have no encrypted programs, by the Apple Wiki; whether their driver still asks isn't checked.

Sources: [intel-guests.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-0yh58v/docs/apple-silicon/intel-guests.md), [rosetta-options.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-0yh58v/docs/apple-silicon/rosetta-options.md), [cpu-emulator.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-0yh58v/docs/apple-silicon/cpu-emulator.md).
