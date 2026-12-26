# Which macOS versions start on Apple silicon, and what each needs

For macOS 12.0.1 to 27.3.1. **Nothing here has started on a Mac yet except 27.3.1.** It was read on Linux on 26 December 2026: from Apple's restore images and updates, and from Apple's public kernel source.
What each change does and why is in [`loader.md`](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon/loader.md); this page adds which version needs it.

- [`compat/arm64/versions.tsv`](../compat/arm64/versions.tsv) is the list for programs, a line for each build.
- `compat/arm64/run.sh` finds it again: the boot test's own loader puts each version's kernel in memory on Linux, and `places.c` says which places it found. Nothing of Apple's runs there or is kept.

## Builds

| macOS | Builds with a kernel for a VM | Restore images | Newest, as an update only | Builds without one |
|---|---|---|---|---|
| 11 | none | | | all 33 |
| 12 | 27 | 12.0.1 to 12.6.1 | 12.7.6 | 12.4 21F2092 |
| 13 | 30 | 13.0 to 13.6 | 13.7.8 | 13.4 22F2073, 13.4.1 22F2083, 13.6.2 (both) |
| 14 | 32 | 14.0 to 14.6.1 | 14.8.10 | 14.1 23B2077, 14.1.1 23B2082, 14.1.2 23B2091 |
| 15 | 30 | 15.0 to 15.6.1 | 15.8.5 | |
| 26 | 21 | 26.0 to 26.6.2 | 26.7.5 | 26.0.1 25A8364 |
| 27 | 6 | 27.0 to 27.3.1 | | 27.2.1 26B7131 and 26B8132 |

- **146 builds.** Those without a kernel for a VM were made for single new Macs; the same version exists with one.
- Apple's restore images end with the last version before the next macOS. The security updates after it exist only as whole updates, which hold the same kernel (`kernelcache.release.vma2`), device tree and recovery system.
- One image that others list is gone from Apple's server: 15.2 24C2101.

## What differs

| | 12.0 to 12.2 | 12.3 to 12.7 | 13 | 14.0 | 14.1 to 14.3 | 14.4 to 14.8 | 15 | 26 | 27 |
|---|---|---|---|---|---|---|---|---|---|
| Room for the kernel's arguments | 608 | 608 | 608 | 1024 | 1024 | 1024 | 1024 | 1024 | 1024 |
| Settings store | CHRP | V3 | V3 | V3 | V3 | V3 | V3 | V3 | V3 |
| Interrupts of PCI devices | lines | lines | lines | messages | messages | messages | messages | messages | messages |
| Calls for keys that wait without end | 0 | 0 | 0 | 0 | 18 | 19 | 19 | 19 | 19 |
| `avp-ctrr` in the tree, which we leave out | no | no | no | no | no | no | no | yes | yes |
| `avp-sealed-registers`, which has to stay | no | no | no | no | no | no | no | no | yes |
| Image4 waits 10 ms after each setting | not found | not found | not found | not found | not found | not found | not found | not found | yes |
| Clock's node | `rtc` | `rtc` | `rtc` | `pl031-rtc` | `pl031-rtc` | `pl031-rtc` | `pl031-rtc` | `pl031-rtc` | `pl031-rtc` |
| Trust cache's form | 1 | 1 | 2 | 2 | 2 | 2 | 2 | 2 | 2 |
| Recovery's disk in the image | plain | plain | plain | plain | plain | plain | encrypted | encrypted | encrypted |

The same in all 146: the kernel is one collection of kernel and drivers, laid out the same way; the check for a sealed root disk, the kernel's last word at a shutdown, and the key store's `load`, `save` and `IOSleep` are found by the loader as it is.

## Two ways to start

**Fast** is trimmed as far as it goes. **Compatible** is Apple's recovery nearly as it is: a change is only there when its row says what fails without it.

| Change | Versions | Kind | Fast | Compatible |
|---|---|---|---|---|
| Kernel's calls for keys answered by our monitor, or not waited for | 14.1 to 27 | **needed to start** | shared keys, no wait | answered (`hvc #1`), keys for each program |
| the same | 12 to 14.0 | not needed | nothing to change: the kernel goes on when the call is refused | nothing to change |
| Check of the root disk skipped | all | needed for our own disk only | yes | no: recovery's disk as a RAM disk |
| Key store says "nothing stored" after 2.5 s | all | needed by apps, not by commands | yes | open: a storage in the monitor would take its place |
| Image4 without its 10 ms wait | 27 | speed | yes | no |
| Call to our monitor after "CPU halted" | all | convenience: a clean end | yes | open: a power chip in the monitor would take its place |
| Our program as process 1, about 40 of 240 jobs, no drivers for real Macs, HFS+ | all | speed | yes | no |
| System Integrity Protection off | all | speed, not proven | yes | no |
| `-restore`, `osenvironment=upgrade` | all | speed | yes | no |
| `-noprogress` | seen on 27 | needed without a screen | yes | to be tried with a screen's size in the arguments instead |
| `-nobsdmgroot` | all, the text is in each kernel | not tried without | yes | to be tried without |

**In the monitor, not in the guest**, so they hold for both ways:

| What | Versions | What fails without it | How we know |
|---|---|---|---|
| The memory's whole size 416 bytes earlier in the arguments | 12, 13 | the kernel reads 0 there | `boot_args` in `pexpert/arm64/boot.h` of XNU 8019, 8792 and 10002 |
| Settings store in the CHRP form, with its checksums | 12.0 to 12.2 | "panic" when the checksum over the store is wrong | `IONVRAM.cpp` of XNU 8019 (only CHRP) and 8020 (V3 too) |
| An interrupt line for each PCI device | 12, 13 | disks, network and commands get no interrupt | the tree has no `msi-frame-index` and no third range for the interrupt controller; `interrupt-base` is 64 |
| A processor without matrix instructions (SME) | 12 to 14 | 14.6.1 panicked with large ones under emulation. Whether a real M4 or M5 does it too isn't known | [Ambrosia's notes](https://github.com/steelbrain/ambrosia/blob/master/docs/machine.md); 14.5 is the first with the argument `enable_sme` |

All four are in [`compat/arm64/patch`](../compat/arm64/patch), with tests. The patch fits the Apple silicon branch at the commit in `compat/arm64/ref`.

## What may go wrong in the first test

- **12.0 to 13.3 on an M4 or newer.** With Apple's own framework these guests stayed black until the Mac ran macOS 15.2 ([Apple's forum](https://developer.apple.com/forums/thread/768674), [Eclectic Light](https://eclecticlight.co/2025/04/21/the-perils-of-virtualisation-on-m4-macs/)).
  Nobody has said why, so our monitor may meet the same.
- **12 to 14.0 share all keys** between programs, because their calls for keys are refused and nothing in the kernel is changed.
- **26 encrypts while it mounts its disk**; our AES device does that for 27, not tried with 26.

## Open: macOS 11

None of its 33 builds, 13 images and 20 updates, has a kernel for a VM, and none names a virtual Mac in its list. The first is 12.0.1. This confirms what `loader.md` says about 11.0.1 and 11.6. It has to be supported later. What it would take:

- **A real Mac's kernel**, such as the M1's. It drives the processor's own interrupt controller (AIC), clock, power, serial port and storage. Our monitor would have to stand in for each, and for the parts that kernel asks for at its start.
  [m1n1](https://github.com/AsahiLinux/m1n1) starts such kernels on a real M1 and passes the hardware through, which a guest of Apple's framework can't have.
- **Or our own kernel** from Apple's public source for 11 (XNU 7195), built for a virtual Mac as 12's source allows, with 11's recovery on it. The drivers for a VM would have to come from 12, which mixes two versions; whether they load isn't known.
- On Intel Macs 11 starts already.

## Sources

Apple: restore images and updates on updates.cdn-apple.com; [XNU's source](https://github.com/apple-oss-distributions/xnu), read. Addresses of images: [ipsw.me](https://ipsw.me) and Apple's list in the Wayback Machine. Read, not copied: Ambrosia (GPL-2.0-or-later or LGPL-3.0-or-later).
