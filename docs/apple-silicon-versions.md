# Which macOS versions start on Apple silicon, and what each needs

For macOS 12.0.1 to 27.3.1. **Nothing here has started on a Mac yet except 27.3.1.** It was read on Linux on 26 December 2026: from Apple's restore images and updates, and from Apple's public kernel source.
What each change does and why is in [`loader.md`](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon/loader.md); this page adds which version needs it.

- [`compat/arm64/versions.tsv`](../compat/arm64/versions.tsv) is the list for programs, a line for each build.
- `compat/arm64/run.sh` finds it again: the boot test's own loader puts each version's kernel in memory on Linux, and `places.c` says which places it found. Nothing of Apple's runs there or is kept.

## Builds

| macOS | Builds with a kernel for a VM | Restore images | Newest, as an update only | Builds without one |
|---|---|---|---|---|
| 11 | none ready-made; 11.3 and 11.3.1 hold one for VMs on their disk | 11.0.1 to 11.6 | 11.7.11 | see "macOS 11" below |
| 12 | 27 | 12.0.1 to 12.6.1 | 12.7.6 | 12.4 21F2092 |
| 13 | 30 | 13.0 to 13.6 | 13.7.8 | 13.4 22F2073, 13.4.1 22F2083, 13.6.2 (both) |
| 14 | 32 | 14.0 to 14.6.1 | 14.8.10 | 14.1 23B2077, 14.1.1 23B2082, 14.1.2 23B2091 |
| 15 | 30 | 15.0 to 15.6.1 | 15.8.5 | |
| 26 | 21 | 26.0 to 26.6.2 | 26.7.5 | 26.0.1 25A8364 |
| 27 | 6 | 27.0 to 27.3.1 | | 27.2.1 26B7131 and 26B8132 |

- **146 builds.** Those without a kernel for a VM were made for single new Macs; the same version exists with one.
- Apple's restore images end with the last version before the next macOS. The security updates after it exist only as whole updates, which hold the kernel (`kernelcache.release.vma2`), the device tree and the recovery system too.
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
| Recovery's disk in the restore image | plain | plain | plain | plain | plain | plain | encrypted | encrypted | encrypted |

The same in all 146, checked again with the boot test 0.0.29: the kernel is one collection of kernel and drivers, laid out the same way; the check for a sealed root disk, the kernel's last word at a shutdown, and the key store's `load`, `save` and `IOSleep` are found by the loader as it is.

## Two ways to start

**Fast** is trimmed as far as it goes. **Compatible** is Apple's recovery nearly as it is: a change is only there when its row says what fails without it.

| Change | Versions | Kind | Fast | Compatible |
|---|---|---|---|---|
| Kernel's calls for keys answered by our monitor, or not waited for | 14.1 to 27 | **needed to start** | shared keys, no wait | answered (`hvc #1`), keys for each program |
| the same | 12 to 14.0 | not needed | nothing to change: the kernel goes on when the call is refused | nothing to change |
| Check of the root disk skipped | all | needed for our own disk only | yes | no: recovery's disk as a RAM disk |
| Key store says "nothing stored" after 2.5 s | all | needed by apps, not by commands | yes | open: a storage in the monitor would take its place |
| [Shorter list of drivers](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon/driver-list.md) | all | speed, not measured yet | once measured | no |
| Image4 without its 10 ms wait | 27 | speed | yes | no |
| Call to our monitor after "CPU halted" | all | convenience: a clean end | yes | open: a power chip in the monitor would take its place |
| The guest's `host_get_io_master` instead of `host_get_io_main` | 12 | **needed to start** when our program is process 1, needed by our agent otherwise | in our program | in our program |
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

All four are in [`compat/arm64/patch`](../compat/arm64/patch), with tests. The patch fits the Apple silicon branch at the commit in `compat/arm64/ref`; with it the test app builds on Linux and its tests pass.

## Our own programs in the guest

`compat/arm64/links.sh` compares every library function that they take with what each version's recovery has: 12.0.1, 12.3, 12.7.6, 13.0, 13.7.8, 14.0, 14.8.10, 15.0.1, 15.8.5, 26.0 and 26.7.5.

- **One is missing, in 12 only:** `host_get_io_main`, by which `uvm-init` and `uvm-net` reach the drivers for the network card. Up to 12 it is called `host_get_io_master`.
  `uvm-init` is process 1, so without a change no macOS 12 gets to a first command. [`compat/arm64/patch-guest`](../compat/arm64/patch-guest) takes whichever name is there. A Mac has to build the two programs once.
- `uvm-window`, `uvm-draw`, `uvm-where`, `uvm-any`, `uvm-bar.dylib` and the window test find everything in all eleven. `uvm-remote` is written in Go and wasn't compared.
- The files that the base's recipe changes are there in all of them (12.3 not looked at): `launchd`, its job list, the script for the data volume, the name service and `appleeventsd`.
- Safari is in recovery up to 15, as `/Applications/Safari.app`; Web Browser takes its place from 26.0. Terminal, Disk Utility and Startup Disk are in all.

## Making a base from each version

| Versions | From | What it takes |
|---|---|---|
| 12.0.1 to 14.6.1 | restore image | recovery's disk is plain, 1.7 to 2.1 GB |
| 15.0 to 15.6.1, 26.0 to 26.6.2, 27 | restore image | encrypted, 0.8 to 1.3 GB; the app gets the key from Apple's public address, as it does for 27.3.1 |
| 12.0.1 to 26.7.5, the newest of each release too | whole update | plain in all of them: `arm64eBaseSystem.dmg`, 0.5 to 1.0 GB, a patch to nothing in xz pieces. `compat/arm64/recovery.py` unpacks it; the app can't yet |

The app has one address, 27.3.1's, and one folder. For other versions it needs the address as a setting and a folder for each.

## First test

Oldest and newest restore image of each release, five starts each, one release for each VM:
12.0.1, 12.6.1, 13.0, 13.6, 14.0, 14.6.1, 15.0, 15.6.1, 26.0, 26.6.2, 27.0, 27.3.1. Addresses: [`compat/arm64/images.json`](../compat/arm64/images.json).

1. **Kernel and the image's small RAM disk**, about 0.2 GB for each version, 2.9 GB in all. It shows whether the kernel starts, finds its devices and reaches our first program.
2. **Recovery as the base**, 0.8 to 2.1 GB for each, 18 GB in all, for the versions that passed.
3. After that the newest of each release from the updates, then every other build.

## What may go wrong in the first test

- **12.0 to 13.3 on an M4 or newer.** With Apple's own framework these guests stayed black until the Mac ran macOS 15.2 ([Apple's forum](https://developer.apple.com/forums/thread/768674), [Eclectic Light](https://eclecticlight.co/2025/04/21/the-perils-of-virtualisation-on-m4-macs/)).
  Nobody has said why, so our monitor may meet the same.
- **12 to 14.0 share all keys** between programs, because their calls for keys are refused and nothing in the kernel is changed.
- **26 encrypts while it mounts its disk**; our AES device does that for 27, not tried with 26.

## What two other projects change in 12.0.1's kernel

[vma2pwn](https://github.com/nick-botticelli/vma2pwn) and [Virtual iBoot Fun](https://github.com/NyanSatan/Virtual-iBoot-Fun) start 12.0.1 (21A559) in Apple's own framework with changed boot loaders. `compat/arm64/others.py`
finds which functions their kernel changes touch. **They share no place with us,** and nothing they change is known to be missing on our way:

| Function | Who | What the change does | Do we need it? |
|---|---|---|---|
| AMFI: is this program in a trust cache, does it have to be | both | every program counts as trusted | no: our loader hands over a trust cache with our own programs |
| AMFI: start of a program, three boot arguments, a table | vma2pwn | unknown programs may run, arguments work without permission | no, for the same reason. `lp-sip0` in our tree allows the arguments |
| Kernel: reading `lp-sip0` and its neighbours under `/chosen/asmb` | vma2pwn, four places | system protection can be off | no: we write that part of the tree ourselves |
| Kernel: programs for iOS | vma2pwn | they may start in the usual way | no |
| Image4: the check of a signed file's properties | both | changed files pass | no: nothing changed is loaded through it |
| **Image4: after the chip's identity, and twice where the seeds for nonces are read** | both | a check there no longer stops the start | **not known.** It reads chip values from the tree and the seeds from the settings store. We write both, and 27.3.1 is content with them. If 12.0 to 12.2 stops in AppleImage4, look here first |
| One value in the kernel's constant data | vma2pwn | not found out | not known |

## macOS 11

**State of 27 December 2026.** Each release that Apple still serves can run on a kernel of its own, with nothing from another release. Looked at are the first, the last and those where something changes:

| Release | Kernel | State |
|---|---|---|
| 11.0 | | can't be had: it only came installed on the first M1 Macs |
| 11.0.1 | `kernel.release.t8020`, the Transition Kit's (ADP3,2, A12Z), from its own system disk, joined with drivers from the same disk | on an M5 Max: answers our first command, with 1 and with 4 processors |
| 11.1, 11.2.3 | the same | on an M5 Max: answer our first command, one processor |
| 11.3, 11.3.1 | `kernel.release.vmapple`, Apple's first for a VM | 11.3 answers our first command after 0.12 to 0.13 s, 20 of 20 starts; 11.3.1 after 113 to 123 ms, 6 of 6 |
| 11.4, 11.5.2, 11.6 | `kernel.release.t8020` again: they have the drivers for a VM, but no kernel for one | 11.6 answers our first command on an M5 Max; 11.4 and 11.5.2 laid out on Linux |
| 11.7.11 | the same; only served as a whole update of 11.5 GB, of which 61 MB hold the kernel and its drivers | its whole recovery system runs on an M5 Max and answers our first command; Terminal and Disk Utility open, with two files of the full system |

The code is in `arm64-boot-test/old/`, the story in `docs/journey/notes/versions-03-macos-11-on-its-own-kernel.md`. What follows is the study from before the first try, kept as it was, but for one mistake in it: it says that no build of macOS 11 has a kernel for a VM.
11.3 and 11.3.1 have one, only not in a ready-made kernel file.

### The study before

None of the ready-made kernel files in its 33 builds, 13 images and 20 updates, is for a VM; 12.0.1 is the first. So it takes a real Mac's kernel, or our own. Pedro's idea is the kernel of the Developer Transition Kit (ADP3,2 with an A12Z),
and it is the best first target. Read on Linux (`compat/arm64/dtk.py`, 11.0.1 and 11.2.3).

**Where it is.** In six public restore images: **11.0.1, 11.1, 11.2, 11.2.1, 11.2.2 and 11.2.3**, as `kernelcache.release.j273`, 86 MB unpacked, with its device tree of 266 nodes. Not in 11.3 or later, and in no update.
The images of 11.0.1 to 11.2.3 also hold a second kernel for the same chip, `t485` ("iProd99,1").

| | Transition Kit, 11.2.3 | M1, 11.2.3 | VM, 12.0.1 |
|---|---|---|---|
| Kinds of reads and writes of system registers that the VM's kernel hasn't got | **134** | 420 | |
| Written for the hypervisor's level (EL2), which a guest doesn't start in | **no** | in part | no |
| Entries to Apple's own protected level (`genter`), which a guest hasn't got | **0** | 7 | 0 |
| Instructions of Apple's matrix unit | **0** | 168 | 0 |
| Its virtio, GIC and generic PCI drivers | none | none | all |

**What its kernel needs from a machine.** The two trees differ little here:

| Device | Transition Kit | M1 | Our plan |
|---|---|---|---|
| Interrupts | `aic,1` | `aic,1` | needed: a new, small device in the monitor, one for both |
| Timer | ARM's own | ARM's own | there already |
| Serial port | `uart-1,samsung` | the same | needed to see anything: a new device with eight registers |
| Memory controller's lock registers (`chosen/lock-regs`) | yes | yes | needed: the kernel panics without the node. It only reads limits and writes a lock, so plain numbers do |
| Processor's own registers, about 134 kinds: performance counters, tuning, kernel text lock (KTRR), page permissions (APRR), signals between processors | trap to the monitor | more, and other ones | store and give back, as we do for 12 to 27; signals between processors need a real answer from the second processor on |
| Power and clocks, IOMMUs (DART), NVMe storage behind a coprocessor, secure processor, graphics, USB, PCIe | drivers wait for their nodes | the same | leave the nodes out; not seen that it starts without them |

- **Storage:** none needed at first. The kernel can take its root from a RAM disk, so recovery is mapped in from a file, as in today's compatible start.
- **Commands:** over the serial port at first, since there is no vsock driver.
- **Network and a disk to write on** are the hard part: there is no virtio driver in this kernel. It does have Apple's drivers for an Intel I210 network card and for USB 3 controllers on PCI, but the only PCI host it knows is
  the A12Z's own. Either we imitate that one, or we add a small driver of ours to the kernel collection. Not studied.

**What a VM on an M5 can't give:** APRR and the protected level behind it. Without it page permissions stay as the page tables say: the protection between the kernel and its page table code is gone, but the code should run.
That is what others saw: Zhuowei Zhang [started](https://worthdoingbadly.com/xnuqemu3/) a kernel collection of a macOS 11.0.1 beta for the A12Z in QEMU up to launchd, with no change to the kernel's file, signature checks turned off from a debugger,
an iPad's device tree with all hardware off but the serial port, and an iOS RAM disk. It ran with one processor, and QEMU ignored pointer authentication. 16 KB pages are the same everywhere.
Two instructions that compress memory pages (`wkdmc`, `wkdmd`) aren't in the VM's kernel; whether a guest may use them isn't known, and it matters only when memory runs short.

**Judgement**

1. **Transition Kit first.** It is made for a chip without a hypervisor, so it starts at a guest's level, and someone has shown that a kernel for this chip starts with little more than a serial port. Its limit: 11.0.1 to 11.2.3. Whether its last kernel also runs the recovery of 11.3 to 11.7.11 is a guess worth one try.
2. **M1 later,** for 11.3 to 11.7.11, if that try fails. The interrupt, serial and lock devices carry over. Its kernel uses Apple's protected level and is started at EL2, and neither was tried in a guest by us.
3. **Our own kernel last.** Apple's source for 11.0.1 names the A12Z as a target, but leaves out headers and the drivers. It would help to look inside, not to ship.

**First small step,** all on Linux: the loader takes this kernel and a tree with one processor, interrupts, serial port and lock registers, and the monitor gets the two devices, with tests.
Then one start on a Mac with the image's own RAM disk. It has passed when the kernel's first line comes out of the serial port. On Intel Macs 11 starts already.

## Open: drivers of others, for the later start of full macOS

Read in [Steven Michaud's notes](https://gist.github.com/steven-michaud/fda019a4ae2df3a9295409053a53a65c) on kernel extensions in a VM. Nothing to build now.

- **Drivers from others live in a second kernel collection.** The kernel finds it by an entry, `AuxKC`, under `chosen/memory-map` in the device tree. Apple's loader for VMs leaves that entry out before 27.
  Our loader writes the tree, so the compatible start can put the entry in without changing anything of Apple's.
- **Making that collection inside the VM is refused** by `AppleVPBootPolicy`, a driver in the VM's kernel: a check of the user's credentials fails there. The notes switch off two calls of that check in the kernel.
  For us a change there needs its own entry, or the collection is made outside the VM.
- **It may also help macOS 11:** the same entry could bring a small network and disk driver of ours to a kernel that has none. A guess, not tried.

## Sources

Apple: restore images and updates on updates.cdn-apple.com; [XNU's source](https://github.com/apple-oss-distributions/xnu), read. Addresses of images: [ipsw.me](https://ipsw.me) and Apple's list in the Wayback Machine. Read, not copied: Ambrosia (GPL-2.0-or-later or LGPL-3.0-or-later).
For macOS 11: [Zhuowei Zhang's start of an A12Z kernel in QEMU](https://worthdoingbadly.com/xnuqemu3/); XNU 7195.50.7.100.1 (`start.s`, `amcc_rorgn.c`, `pe_serial.c`, `board_config.h`); the pages of
[qemu-t8030](https://github.com/TrungNguyen1909/qemu-t8030/wiki/Bringing-up-the-emulator) and [Inferno](https://github.com/ifquant/Inferno) (GPL-3.0 and AGPL-3.0), which emulate Apple chips for iOS with their NVMe storage; no code of theirs was opened.
vma2pwn (LGPL-3.0) and Virtual iBoot Fun (no licence stated): only which functions they change was taken over; Steven Michaud's notes on kernel extensions in VMs.
