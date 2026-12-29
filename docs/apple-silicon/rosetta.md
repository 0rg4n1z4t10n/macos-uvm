# Intel programs in the VM: Rosetta

29 December 2026, M5 Max, macOS 26.7.2 outside. **Rosetta runs in all of 27.3.1 and in its Recovery**, with Apple's own kernel. Two changes in that kernel's memory, and one in the VM's own copies of Rosetta's two translators, make it start and calculate as on the Mac.

## Where it comes from

One release per VM: everything is 27.3.1's own (26C91), from Apple's servers.

| Piece | Where |
| --- | --- |
| `oahd`, `oahd-helper`, `oahd-root-helper`, `runtime`, `translate_tool`, `debugserver` in `/usr/libexec/rosetta`, and both launchd jobs | on the system volume of all of macOS already. Recovery lacks them |
| `libRosettaRuntime`, `libRosettaAot.dylib`, three links, a marker file | `RosettaUpdateAuto.pkg`, 248 KB, from the catalogue `index-rosettaupdateauto-1` on swscan.apple.com, which has one package for each build. Signed by Apple's Software Update certificate |
| The libraries for Intel programs, `dyld_shared_cache_x86_64*`, and their translation, `aot_shared_cache.*` | `Cryptex1,RosettaOS` in the release's image: a volume of its own, 5.6 GB to fetch, 6.5 GB on the disk, not encrypted. macOS 27 looks for it at `/System/Cryptexes/Rosetta`, a link into the Preboot volume. Attached read only as a disk and mounted there |
| `/usr/lib/dyld` and the system's tools with a part for Intel | all of macOS has them, Recovery's have only the ARM part |

The trust list of that cryptex, and the two libraries' checksums, go to the kernel with the others.

## Why the VM restarted

At the first way back into an Intel program the kernel ended: `Undefined kernel instruction: instr=d51ef860`, the same in all of macOS and in Recovery. For a translated thread the kernel does three things that it does for no other:

| Register | Meaning | In our VM |
| --- | --- | --- |
| `ACTLR_EL1` bit 1 (EnTSO) | memory in Intel's order | works, the hypervisor answers each access itself, about 0.8 us |
| `ACTLR_EL1` bits 4, 5, 6 (EnAPFLG, EnAFP, EnPRSV) | PF and AF from the processor, floating point as on Intel | have no effect that we could see. From outside, Hypervisor.framework refuses them (bad argument) and takes only bit 1 |
| `S3_6_C15_C8_3` | the flags P and A of a thread (bits 1 and 2) | undefined instruction |
| `S3_6_C15_C2_5` | a thread's settings for floating point | undefined instruction |

Measured with a VM of a few instructions (`rig/x86/registers.c`): after 0x72 is written, `ACTLR_EL1` reads as 2, so only the memory's order stays. The two registers of Apple's own depend on the interrupt controller. In a VM with
Hypervisor.framework's own controller (`hv_gic_create`), which ours needs for its speed, they are undefined instructions. Without it each access comes out to the monitor, which could answer, but it would still have no PF and AF to give.
A call that would open Apple's own registers to a VM isn't among this macOS's exported ones.

The names are in Apple's public `proc_reg.h`, the code that uses them isn't public. Four ways into the kernel read both, one way out writes both: ten instructions.
12.6.1, 13.6, 14.6.1, 15.6.1 and 26.6.2 have the same ten (counted, not tried).

## What we change

1. **The ten accesses** (`find_own_registers`, `without_own_registers` in `src/loader.c`): a read gives 0, a write does nothing. `UVM_OWN_REGISTERS=1` leaves them, and the first Intel program ends the VM.
2. **The memory's order changes only between programs of different kinds** (`order_kept`). Apple's kernel switches it off at every way in and on at every way out, two reads and two writes, each through the
   hypervisor. Now it stays as it is in the kernel, which is right in either order, and the way out compares the program's kind with what this processor is set to, kept in `SCXTNUM_EL1`, a register that macOS leaves alone.
   ARM programs still run in ARM's order. `UVM_ORDER_EACH_TIME=1` is Apple's way.
3. **The flag PF** is worked out from the other flags or from the result, see "The flag PF". `UVM_NAN=0` leaves Rosetta as Apple made it.

## Is it right?

`rig/x86/flags.c`, `try.c` and `parity.c`, in the VM and with Rosetta on the Mac itself:

| | The Mac | VM, Apple's Rosetta | VM, ours |
| --- | --- | --- | --- |
| CF, ZF, SF, OF and the result after 400,000 adds and subs of 8 to 64 bits | all right | all right | all right |
| **PF** after the same | all right | **always 0**, so half of them wrong | all right |
| PF after 57 kinds of whole-number instruction, read in six ways | all right | wrong | all right |
| **AF** after the adds and subs | all right | **always 0** | **always 0** |
| 0/0, small numbers, FTZ and DAZ, min with NaN | as on Intel | as on Intel | as on Intel |
| Two threads, 2,000,000 rounds, out of Intel's order | 0 | 0 | 0 |
| The same as an ARM program | 142,101 | 66,098 to 148,782, so ARM programs keep their own order | |
| ud2 and a signal, code made and changed at run time | right | right | right |

AF shows only through `pushf` and `lahf` in a 64-bit program, since the instructions that calculate with it (`daa`, `aaa`) don't exist there. Emulators and debuggers may read it. **It is wrong without a word** and stays on the open list.

[Project Malum](https://github.com/Cam396/ProjectMalum)'s four test programs, built by us from source, each against the Mac's own Rosetta (which gives an M1's answers but for the last digits of four estimates):

| 29 December 2026 | VM, Apple's Rosetta | VM, ours, full 27.3.1 | VM, ours, Recovery |
| --- | --- | --- | --- |
| `sselanes`: 95 results of single floating-point instructions, 105 with AVX | all the same | all the same | all the same |
| `x86libs`: 117 results of Apple's libm, libc and Accelerate, and 3 of its own code | all the same | all the same | all the same |
| `pfcheck`: PF after comparisons, 65 lines | **36 differ** | all the same | all the same |
| `x86signal`: registers over signals | another sum than the Mac, since PF is 0 | the Mac's sum, 159,669 signals, no wrong round | the Mac's sum, 101,107 signals, no wrong round |

## The flag PF

After a comparison with NaN an Intel processor says "equal" (ZF) and sets PF, which then means "can't be compared". After whole-number instructions PF says if the result's lowest byte has an even number of ones. Rosetta reads it from bit 26 of
NZCV, and AF from bit 27. Apple's processors fill the two only with bit 4 of `ACTLR_EL1`, and Hypervisor.framework gives a VM bit 1 alone. In a VM both are 0, always. So NaN equals every number: `isnan` says no, and V8's test for small whole numbers
takes NaN for one. Nothing complains.

Nobody but Rosetta can fill in for the processor here, so the change is in what Rosetta writes:

- **What it translates itself** (`src/compared.c`, `guest/rosetta.c`). Both translators, `libRosettaAot.dylib` for programs ahead of time and `libRosettaRuntime` for code that turns up while a program runs, hand each finished instruction to one small function.
  `uvm-rosetta` puts a piece of ours in front of it, in the empty end of the file's code, in the VM's own copies. When Rosetta fetches PF, ours looks back for the instruction that set the flags. If its result is still in a register, PF is worked out of that:
  three `eor`, each folding the byte in half, and a fourth that turns the answer round. A comparison that keeps no result gets a spare register to keep it in. After a floating-point comparison, and where the result can't be had, PF is "Z and not C", which
  is what `axflag` leaves for "can't be compared" and for nothing else.
- **Apple's Intel libraries** come translated already, 3 GB in signed files. Nothing can be put in between there, so the two instructions that fetch PF after a floating-point comparison become two others of the same length (`cset`, `csel`). That happens in
  memory, each time the kernel reads a page of a signed file: the function that would compare the page's checksum, which our VM leaves empty, does this instead (`numbers_compared` in `src/loader.c`). Apple's files stay as they are.

Because the two copies no longer fit their signatures, all this needs the page checks off, which is our VM's normal state. With them on (`UVM_VMM_SECURE=1`) Rosetta is Apple's, PF included.

What stays wrong: AF. PF after a whole-number instruction inside Apple's own libraries. PF after a whole-number instruction if a signal arrives between it and the instruction that reads PF, if a jump lies between the two, or if the program has
overwritten the result by then. A place in Apple's libraries whose two instructions lie on two pages, about one in 1,000. In all of these PF is now right after a comparison and after a result of zero, and 0 otherwise, as before.

Cost: none that shows. Click to first picture, five starts each in turns, without and with it: Terminal 3,201 and 3,158 ms, Calculator 3,008 and 3,005 ms (medians, load 5). A hundred million adds with `setp` behind each: 80 ms before, 88 to 99 after.

Malum changes Rosetta's translator too, in the way of [Pectin](https://github.com/Cosmo/pectin), and translates Apple's libraries again. We took the tests and the question from there, not code.

Floating point is right on this Mac without bit 5 and the second register, most likely because it has FEAT_AFP, the standard form of the same. **A Mac without it (M1) wasn't tried**, and there a wrong result would be silent too: run flags.c first.

## How fast

Our own little jobs (`speed`), ns a step, best of the run; other VMs ran beside the VM's columns, the Mac's column was quiet:

| | Rosetta on the Mac | VM, Apple's way | VM, ours | an ARM program in the VM |
| --- | --- | --- | --- | --- |
| integers | 231 | 228 | 249 | 151 |
| memory chase | 53 | 53 | 85 | 51 |
| copy | 43,475 | 44,231 | 45,827 | 58,469 |
| floats | 10.6 | 10.7 | 10.8 | 8.9 |
| system call | 184 | **3,461** | **143** | 89 |
| files | 7,341 | 17,476 | 5,177 | 4,355 |
| new memory page | 496 | 3,812 | 430 | 123 |
| handoff between threads | 5,581 | 22,800 | 14,069 | 11,176 |
| fork | 2,102,000 | 2,898,000 | 2,006,000 | 388,000 |
| start of a program | 7,320,000 | 9,519,000 | 4,202,000 | 693,000 |

The very first Intel program after a start took 0.6 to 4.2 s, the next one 15 to 55 ms.

## A window

`rig/x86/window.c`, an Intel program that opens a window in all of 27.3.1: AppKit, a text, a button, and the paravirtual graphics card fills 4096 of 4096 bytes for it. Picture looked at, all right.
Apple's own apps of macOS 27 have no part for Intel any more, so none of them can be tried this way.

## Recovery

The same cures. Recovery has no `oahd` running in this test (our own process 1, no launchd), and Rosetta then translates while the program runs: `/bin/echo` for Intel answers, both tests above give the same results, a program's
start takes 16 ms instead of 4. For the test the files were copied onto the root disk, writes thrown away.

## Open

- AF, and the rest of PF, see above
- A Mac without FEAT_AFP
- Real Intel apps, and releases other than 27.3.1
- A layer for Rosetta: 10 MB of files and the 6.5 GB disk, fetched only when somebody wants Intel programs
- The old way in `rosetta_parts` takes the Mac's own files, of another release. It goes once the layer is there
