# Boot time: what we changed, why, and what each change gave

From over a minute to about 2 seconds on a quick Mac, 3 to 4 on a slow one, one change at a time. One entry for each setting, change, patch and decision that touches boot time, in use or dropped.
The target since 24 December, 15:52 UTC: 2.5 s inside a VM, as on GitHub's Macs, and 1 s on a Mac itself.
State of 2026-12-25, 03:30 UTC, for Intel Macs, on the VMM branch (`claude/project-thread-zzi2w0`, ffcd143) unless an entry says otherwise.

Apple silicon has its own record, `docs/apple-silicon/decisions.md` on the branch
[`claude/apple-silicon-boot-wmwqgu`](https://github.com/0rg4n1z4t10n/macos-uvm/tree/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon).

How to read it:

- **Time to the first command** runs from the start of the VMM to the answer to a command in the guest. Early figures end at a shell on the serial line.
- **Logs** are branches `vmm-logs/<run>-<name>`. "`412.log` on 51542450532-kernel" is file `412.log` on branch `vmm-logs/51542450532-kernel`.
  Each figure here was read from its log. Those that weren't are marked "not checked".
- **Macs differ.** All are GitHub's Intel Macs, which are virtual machines themselves. The same build took 6 s on one and 10 s on another, and a Mac slows down
  during a session. Only boots of the same session that took turns can be compared. Savings overlap, so they don't add up:
  the benchmark at the end of the project (`vmm/bench/`) measures each piece inside the finished set.
- **The test tool's own time:** a "first command" holds the test program's share. Since 24 December, 16:30 UTC (a76bb88), the program that waits for the VM sends the command itself; before, another one was started for it. That was
  expected to take 0.2 s off, but doesn't: from "agent ready" to the command's end it takes 0.31 s now (20 starts, `170.log` on 51617151300-live) and took 0.32 to 0.35 before (47 starts of the same session). So older and newer figures
  can be compared.
- **Precision:** the sessions that timed starts with `vmm/hostbase/ci/lib.sh` (`007.log`, `071.log`) looked for the VM's answer every 0.1 s, so their times can be up to 0.1 s too long, on both sides alike.
- **Protections of macOS** that a change turns off, who needs them and how to switch them back: [Protections that are off by default](#protections-that-are-off-by-default).
- **State:** *default* (in `vmm/ci/direct-boot.sh`, `vmm/ci/mkbase.sh` or the code), *image* (part of the documented image build, `vmm/recovery/README.md`),
  *fallback*, *open* (written, not settled) or *dropped*.
- **Reasons** come from the commits, scripts and READMEs. Where nobody had written one down, the thread that made the change was asked on 24 December, and the entry says so.

## The way so far

| Step | Time to the first command | Boots | Log |
|---|---|---|---|
| Recovery with launchd, our program as its job | 77.3 s to a shell | 1 | `018.log` on 51446616445-live |
| Our shell started early, from recovery's last boot script | 60.7 s to a shell | 1 | the same |
| Our own process 1 in place of launchd | 35.0 s to a shell | 1 | `028.log` on 51470727310-live |
| Kernel messages off the serial line | 23.9 s (22.8 to 28.5) | 3 | `117.log` on 51507746677-live |
| Trimmed firmware and unpacked library cache | 21.9 s (21.3 to 22.3) | 3 | `119.log` on 51528037137-live |
| No firmware: the VMM starts Apple's kernel itself | 10.3 s (9.9 to 10.8) | 5 | `440.log` on 51549538809-kernel |
| Timers and memory layout fixed on Linux | 9.0 s (8.2 to 9.7) | 5 | `047.log` on 51554522371-kboot |
| Less memory set up by the kernel, disks on virtio | 6.2 s (6.0, 6.4) | 2 | `061.log` on 51582079753-kboot |
| Everything, with an HFS+ root and a process 1 without libraries | 4.0 s (3.6 to 4.4) | 4 | `071.log` on 51600046191-kboot |
| Without 132 drivers, with fewer pages used at the start (entry 42) | 2.4 s (1.9 to 2.8) | 4 | `509.log` and `512.log` on 51641235054-kernel, a quick Mac |
| The same with entry 43, today's defaults | 1.8 s (1.77 to 1.79) | 4 | `096.log` on 51667413330-kboot, a quick, steady Mac |

Middle values up to the firmware rows, averages after that. Different Macs, so the steps are only roughly comparable. In the session of `071.log` the defaults of that time took 5.8 s (5.0 to 6.3), taking turns.
On a second, slower Mac everything together took 4.9 s (4.2 to 6.2) against 7.0 (6.1 to 7.8), four boots each (`071.log` on 51601790695-kboot).
The best series before the last two rows was 3.55 s (3.50 to 4.01, six boots, `007.log` on 51597726132-hostbase), on another Mac.
The set of the last row but one took 2.6 and 3.0 s on an ordinary Mac, against 5.5 and 7.9 with the set before it, in turns (`513.log` on 51641235054-kernel). None of those starts has entry 43. With today's defaults a slower Mac took 3.6 s (2.6 to 4.7, `094.log` on 51664709093-kboot).

Where the time of one start goes today, stretch by stretch, is in
[`vmm/kernel/BUDGET.md`](../vmm/kernel/BUDGET.md).

## All pieces at a glance

| # | Piece | State | What it saved | Turn it off |
|---|---|---|---|---|
| 1 | [Recovery as the base](#1-apples-recovery-system-as-the-base) | default | not measured against a full macOS | no switch |
| 2 | [Our own VMM](#2-our-own-vmm) | default | not measured by itself | no switch |
| 3 | [Early start of our shell](#3-early-start-of-our-shell) | dropped, replaced by 4 | about 18 s | `EARLY=` |
| 4 | [Our own process 1](#4-our-own-process-1-instead-of-launchd) | image | 12 s then, 3 to 5 s on the direct boot | `PID1=` |
| 5 | [No screen](#5-no-screen) | default | 6 s, one boot each | `FB=1` |
| 6 | [Silent serial line](#6-kernel-messages-off-the-serial-line) | default | about 8 s | `BOOT_ARGS` without `serial=0` |
| 7 | [Trimmed firmware](#7-trimmed-firmware-bhyve-min) | fallback | 6.5 s to the kernel's first line | `FWNAME=BHYVE` |
| 8 | [Our own firmware](#8-our-own-firmware-bhyve-uvm) | dropped | 5.6 s more than 7 | not on this branch |
| 9 | [The VMM's own SMC](#9-the-vmms-own-smc) | default | a crash in about 1 of 10 boots | `SMC=`, only in `vm-up.sh` |
| 10 | [Library cache unpacked](#10-library-cache-and-dyld-stored-unpacked) | image | about 1.1 s | `UNCOMPRESS=` |
| 11 | [Smaller cache signature](#11-a-smaller-signature-for-the-library-cache) | image | about 0.3 s | `RESIGN=0` |
| 12 | [Direct kernel boot](#12-direct-kernel-boot) | default | 8 to 15 s | firmware path |
| 13 | [Machine ID and settings store](#13-machine-id-and-an-empty-settings-store) | default | without them it doesn't boot | no switch |
| 14 | [Network card named by our program](#14-our-own-network-start) | default | network 5 to 9 s sooner | `NETKEY=` |
| 15 | [vmnet started alongside](#15-vmnet-starts-beside-the-vm) | default | not measured; the wait was 0.1 to 0.3 s | `UVM_VMM_VMNET_WAIT=1` |
| 16 | [Disk says it is an SSD](#16-the-disk-says-it-is-an-ssd) | default | 0.4 s, one boot each | `UVM_VMM_AHCI_ROTATING=1` |
| 17 | [Timers](#17-timers-on-time) | default | with 18: 2.5 s, not in turns | `UVM_VMM_TIMER_THREAD=ordinary`, `UVM_VMM_TIMER_SIGNAL=always` |
| 18 | [Memory lined up with 2 MB pages](#18-guest-memory-lined-up-with-2-mb-pages) | default | see 17 | `UVM_VMM_MEM_UNALIGNED=1` |
| 19 | [virtio disks](#19-disks-on-virtio) | default | 0.1 to 1.2 s | `DISKDEV=ahci-hd` |
| 20 | [Page records set up later](#20-page-records-set-up-later) | default | 1.7 s of memory setup | `BOOT_ARGS` |
| 21 | [`keepsyms=1`](#21-keepsyms1-the-kernel-keeps-its-symbol-table) | replaced by 42 | 1.3 to 1.5 s in its stage | `BOOT_ARGS` |
| 22 | [No zeroing of zeros](#22-no-zeroing-of-memory-that-is-zero) | default | 1.3 s of memory setup | `FRESH_MEMORY=0` |
| 23 | [Shorter driver list](#23-a-shorter-driver-list) | default | 1.4 s | `TRIM=0` |
| 24 | [Processors made first](#24-all-processors-made-before-the-first-one-runs) | default | nothing; meant against a crash | `UVM_VMM_LATE_CPUS=1` |
| 25 | [Fewer stops before the disk](#25-fewer-stops-before-the-disk) | default | not measured on a Mac | `UVM_VMM_IOAPIC_ALWAYS=1`, `UVM_VMM_SMC_LATE=1` |
| 26 | [Boot flags 0x49](#26-boot-flags-0x49) | default | nothing in the total | `UVM_VMM_BOOT_FLAGS=0x79` |
| 27 | [Process 1 without libraries](#27-process-1-without-libraries) | default | 0.4 to 1.1 s | `PID1=uvm-init` |
| 28 | [Page records in 16 MB steps](#28-page-records-in-16-mb-steps) | default | 0.4 s in its stage | `UVM_VMM_PAGE_CHUNK=0` |
| 29 | [The last page records after 5 s](#29-the-last-page-records-5-s-later) | default again with 42, by a thread that gives way | 0.5 s or more | `UVM_VMM_PAGES_LATER=`, `UVM_VMM_PAGES_PRIORITY=` |
| 30 | [HFS+ root disk](#30-hfs-root-disk) | default | 0.37 s | `ROOTFS=apfs` |
| 31 | [launchd on demand](#31-launchd-on-demand) | image | makes 4 possible | only on a signal |
| 32 | [Memory and processors](#32-memory-size-and-number-of-processors) | default: 4 GB, 4 processors | about 0.3 s per halving | `MEM`, `CPUS` |
| 33 | [Commands over vsock](#33-commands-over-vsock) | default | makes 6 possible | `VSOCK=0` |
| 34 | [Our own kernel](#34-our-own-kernel) | dropped as the product's | nothing | not used |
| 35 | [Tried and dropped](#35-tried-and-dropped) | dropped | | |
| 36 | [Written, not settled](#36-written-not-settled) | open | | off unless set |
| 37 | [Files asked for ahead](#37-process-1-asks-for-files-ahead-and-copies-itself) | default | 0.4 s from process 1 on | `uvm.fork=0`, `uvm.warm=0` |
| 38 | [Name lookups without libnetwork](#38-name-lookups-without-libnetwork) | default, never in a registry's image | 1.2 s to the first web answer | `LIBNETWORK=1` |
| 39 | [One program to start a VM](#39-one-program-to-start-a-prepared-vm) | default for the uvm tool | 0.1 s before the VMM starts | `direct-boot.sh` |
| 40 | [No exit at each PAUSE](#40-no-exit-at-each-pause) | default | not clear: three starts each | `PAUSE_EXIT=1` |
| 41 | [Interrupt routes for slots 9 to 30](#41-interrupt-routes-for-slots-9-to-30) | default | nothing; more than two disks need it | no switch |
| 42 | [The kernel thread's product setup](#42-the-kernel-threads-product-setup-by-default) | default | about 1.7 s | each variable set to nothing |
| 43 | [Hashes for the code only, a shorter list to read ahead](#43-hashes-for-the-code-only-and-a-shorter-list-to-read-ahead) | default | 0.5 s from process 1 on | `CACHE_HASHES=all`, `WARM=` with the old list, when the image is made |
| 44 | [The agent starts bash itself](#44-the-agent-starts-bash-itself) | default on the guest branch | 0.06 s for a first shell command | no switch |
| 45 | [The kernel kept ready for the next start](#45-the-kernel-kept-ready-for-the-next-start) | off on GitHub's Macs: two Macs lost around its starts; to test on a physical Mac | 0.15 s of the VMM's own work | `UVM_VMM_READY=` |
| 46 | [Eight smaller cuts in the kernel's start](#46-eight-smaller-cuts-in-the-kernels-start) | six default, two dropped | 0.5 s on ordinary Macs, nothing on a quick one | each variable set to nothing |
| 47 | [The library cache's signature in two parts](#47-the-library-caches-signature-in-two-parts) | decided: default after release 0.0.7, with 49 | 0.2 to 0.3 s | `CACHE_HASHES=code` when the image is made |
| 48 | [The code signing driver is off](#48-the-code-signing-driver-is-off) | default after 0.0.5 | nothing at the start; 6 s to the first answer of a program signed by a developer | `UVM_VMM_AMFI=1` |
| 49 | [Library code without a hash yet ends no program](#49-library-code-without-a-hash-yet-ends-no-program) | decided: default after release 0.0.7, with 47 | nothing by itself; keeps entry 47's saving, 0.13 s against holding commands back | `UVM_VMM_KILL_UNSIGNED=1` |
| 50 | [Guest memory from the Mac's 2 MB pages](#50-guest-memory-from-the-macs-2-mb-pages) | open, by choice only | 1.1 to 1.3 s on one of GitHub's Macs, three starts each | leave `UVM_VMM_MEM` out |
| 51 | [Four small cuts not timed on a Mac yet](#51-four-small-cuts-not-timed-on-a-mac-yet) | open | not timed | each has its own switch |

## 1. Apple's recovery system as the base

- **What and where:** the guest is macOS's recovery system with our programs added, not a trimmed full macOS. `vmm/recovery/mkrecovery.sh` makes the image on the user's
  Mac; `DISABLE` and `KEEP` take recovery's own apps (window server, installer) out of launchd's list. From 23 Dec, 19:00 on.
- **Problem:** a full macOS starts far more than a build machine needs.
- **Why this way:** recovery is a small macOS (1.1 GB) without a seal, so its files can be changed, and every Mac has it or can get it from Apple (`vmm/README.md`).
  Considered: a trimmed full macOS, and since 24 Dec the Mac's own files (`docs/host-base.md`), whose library cache alone is 5 GB against 0.9.
- **Measured:** nothing against a full macOS.
- **Risks and limits:** few tools and a fifth of macOS's libraries. A changed system volume needs System Integrity Protection off in the guest (`0xFEF`). Code signing checks stay on in the kernel. See [Protections that are off by default](#protections-that-are-off-by-default).
- **Turn it off:** no switch; it is the design.

## 2. Our own VMM

- **What and where:** `uvm-vmm` (`vmm/hv`), from hyperkit (BSD licence), on Apple's Hypervisor.framework. e59bffa, 23 Dec 03:38.
- **Problem:** Apple's Virtualization.framework can't run macOS on an Intel Mac: its emulator lacks instructions that the kernel uses on device memory. QEMU can, but
  gives no control over what happens before the kernel.
- **Why this way:** both others were tried (`vmm/README.md`, "Three ways"). Every later step needs a VMM of our own: the direct boot, changes in the loaded kernel, vsock.
- **Measured:** no boot of the same image on QEMU and uvm-vmm in turns. Early on both had the kernel's first line at 20 to 21 s (`vmm/README.md`, not checked).
- **Risks and limits:** we maintain it. Its device code is tested on Linux with KVM on every change.
- **Turn it off:** no switch.

The guest doesn't start at all without a few of its settings, so they can't be benchmarked: `-w` (unknown processor registers are ignored; without it the kernel never
started, `031.log` on 51470727310-live, `nowire`), the clock rate in CPUID leaf 0x40000010, and 256 bytes of clock memory (AppleRTC panics in some boots with 128).

## 3. Early start of our shell

- **What and where:** `EARLY=1` adds a line to `rc.cdrom.sh`, recovery's last boot script, that starts our shell. 53111ac, 23 Dec 23:25; default from 87c51b9, 24 Dec 00:05.
- **Problem:** launchd started our job only after its boot tasks and about 27 daemons.
- **Why this way:** the script runs before the daemons. Tried beside it: `launchd_log_serial=0`, which didn't help.
- **Measured:** from the kernel's first line to the shell 37.7 s against 56.0 and, with the quieter launchd, 66.0. One boot each (`018.log` on 51446616445-live).
- **Turn it off:** `EARLY=` (empty). `vm-up.sh` leaves it out by itself in images with our process 1.
- **State:** dropped. Still `vm-up.sh`'s default for images with launchd.

## 4. Our own process 1 instead of launchd

- **What and where:** our program sits in the place of `/sbin/launchd`; Apple's stays beside it as `/sbin/launchd.apple`. First a shell script (`PID1=1`, ec1e550,
  24 Dec 00:27), then a C program with agent, network and name lookups (`PID1=uvm-init`, f15aef5, 02:27).
- **Problem:** launchd's boot tasks and services took most of the time after the kernel, and the base may only hold services it can't do without.
- **Why this way:** compared with launchd running only our job, launchd with its boot tasks cut (`TRIM=1` of `mkrecovery.sh`), and its restore mode.
- **Measured:** firmware path: shell at 35.0 s against 47.3 with launchd and only our job, one boot each (`028.log` on 51470727310-live). Direct boot: first command at 9.1 s
  against 14.1 with the cut-down launchd (`133.log` on 51557377563-live), and 10.0 against 12.7 and 13.2 with that and 11.1 and 12.1 in restore mode (`138.log` on 51568827529-live).
  One or two boots each.
- **Risks and limits:** programs that ask launchd for a service fail: GitHub's signed `node`, `hdiutil`, `defaults`, `dscl` (list in `vmm/guest/README.md`). Entry 31 is the way out.
- **Turn it off:** `PID1=` when the image is made.
- **State:** part of the documented image build; `mkrecovery.sh` itself does it only when `PID1` is set.

## 5. No screen

- **What and where:** the VM has no framebuffer. `FB=0` in `vm-up.sh` (1fb1f51, 24 Dec 00:20); `direct-boot.sh` adds one only when asked.
- **Problem and why:** a runner needs no screen, so the direct boot never had one. What it would cost there was never measured (VMM thread's answer, 24 Dec).
- **Measured:** shell at 50.0 s against 56.0, one boot each, and 1.2 s of that came before the kernel (`027.log` on 51470727310-live). Not repeated.
- **Risks and limits:** a VM window, planned for later, needs it back.
- **Turn it off:** `FB=1`, in `vm-up.sh` and, since b8755f9, `direct-boot.sh`.

## 6. Kernel messages off the serial line

- **What and where:** boot argument `serial=0`. In the timed boots from 24 Dec 03:07 (af83066); default of `direct-boot.sh` since 08:59.
- **Problem:** every character on the serial port stops the VM once. A boot printed about 30 KB.
- **Why this way:** the alternative keeps messages and prints whole strings at once (patch 0001 of our own kernel); Apple's kernel can't have that. It became possible with
  commands over vsock, as the shell no longer needs the line.
- **Measured:** 23.9 s against 32.2, middle of three boots each on one Mac, one of the slower ones at 46.9 (`117.log` on 51507746677-live, `quiet` and `plain`).
- **Risks and limits:** a boot that hangs says nothing. `UVM_VMM_MEMDUMP` and `vmm/kernel/msgbuf.py` read the messages from the guest's memory afterwards.
- **Turn it off:** `BOOT_ARGS` with `serial=3`.

## 7. Trimmed firmware, BHYVE-min

- **What and where:** edk2's bhyve firmware without drivers that uvm-vmm has no use for (bb821d5, 23 Dec 18:21), without filling freed memory (c34da46, 24 Dec 03:03), its own
  memory moved to 1 GB (551e44b, 08:19). `FWNAME=BHYVE-min`.
- **Problem:** the stock firmware polled a keyboard controller 26,000 times; it wrote through 195 MB of freed memory, and each first touch of a page is dear in our VMs;
  and boot.efi gives up when the random address it picks for the kernel overlaps the firmware (about 1 boot in 26).
- **Why this way:** each cut came from a trace of the firmware's stops (`vmm/firmware/README.md`).
- **Measured:** the kernel's first line after 10.9 s against 17.4, middle of 6 and 5 boots taking turns; shell after 28.0 s (6 boots) against 31.9 (4 of 5 boots got there)
  (`171.log` on 51540482054-live). As the fallback later: 5 of 5 boots, shell after 28.1 s (`202.log` to `206.log` on 51567430194-live).
- **Risks and limits:** needs more than 1 GB of memory. Two starts in all printed nothing, cause unknown; `vm-up.sh` starts again once after 25 silent seconds.
- **Turn it off:** `FWNAME=BHYVE`.
- **State:** fallback, for systems that the direct boot can't start. Nothing switches over by itself.

## 8. Our own firmware, BHYVE-uvm

- **What and where:** a firmware platform of our own with a one-write disk port (0xB1D0), no network, menu or keyboard. d015b16 and ac9b227, 24 Dec 01:56 and 02:12.
- **Problem and why:** the same as entry 7, taken to the end: 144 port accesses up to the boot loader in place of 232,106 (`vmm/firmware/README.md`, counted in QEMU).
- **Measured:** the kernel's first line after 7.2 s and a shell after 22.4 s, against 10.9 and 28.0 with BHYVE-min, six boots each in turns (`171.log` on 51540482054-live).
- **State:** dropped. The direct boot made it unnecessary the same day; the VMM on this branch lacks the disk port.
- **Turn it off:** not in use. The code is in `vmm/firmware/UvmPkg`.

## 9. The VMM's own SMC

- **What and where:** the VMM answers for Apple's system management chip (96323d9, 23 Dec 18:24). `UVM_VMM_SMC=1`, always on in `direct-boot.sh`; default in `vm-up.sh` since a2600c2, 24 Dec 07:02.
- **Problem:** OpenCore's driver for this (VirtualSMC with Lilu) crashed the kernel in about 1 of 10 boots (commit a2600c2; not counted again here).
- **Why this way:** the direct boot has no OpenCore to add drivers. The keys are read from the Mac's own chip when the guest asks, never stored.
- **Measured:** no time comparison.
- **Turn it off:** `SMC=` in `vm-up.sh`, on the firmware path only.

## 10. Library cache and dyld stored unpacked

- **What and where:** `UNCOMPRESS="System/Library/dyld usr/lib/dyld"` for `mkrecovery.sh`; `repack.sh` makes the larger image once. 77beae0, 24 Dec 03:03; working since 848e37e, 04:12.
- **Problem:** macOS stores its files compressed. Unpacking the cache that every program needs costs processor time at each start.
- **Why this way:** unpacking only the parts that a boot reads saved nothing (`122.log`), and reading ahead only moved the work (`125.log`, `132.log`).
- **Measured:** from the load of process 1 to the first command 3.3 s against 4.5, averages of four boots each in turns; the totals didn't show it, 29.3 against 28.3 s (`122.log` on 51537969821-live).
  The READMEs say 1.3 s.
- **Risks and limits:** 0.4 GB more on disk. The packed image is no larger, 745 MB against 782 (`vmm/recovery/README.md`, not checked). An HFS+ disk (entry 30) always stores it unpacked.
- **Turn it off:** `UNCOMPRESS=`.

## 11. A smaller signature for the library cache

- **What and where:** `vmm/recovery/resign.py` signs the unpacked cache again with 20-byte hashes, 4.3 MB in place of 6.9. 7c13dc3, 24 Dec 09:55; on by default with entry 10 since a3f2169, 10:31.
- **Problem:** the kernel reads and copies the whole signature before the first program with libraries runs.
- **Why this way:** larger pages per hash would be smaller still, but Intel refuses them (`vmm/guest/DECISIONS.md`).
- **Measured:** process 1 took 1.22 s from its load to its first instruction against 1.49, averages of three boots each on the same Mac (`131.log` and `132.log` on 51557377563-live).
- **Risks and limits:** the cache no longer has Apple's signature. Its pages are still checked against ours.
- **Turn it off:** `RESIGN=0`. The HFS+ disk always has the smaller one.
- **Since then:** only the code gets hashes, 2.9 MB (entry 43).

## 12. Direct kernel boot

- **What and where:** the VMM loads Apple's kernel collection itself and jumps to its entry point: no firmware, OpenCore or boot.efi. `-f kcboot`, `vmm/hv/src/lib/firmware/kcboot.c`
  (ee69529, 24 Dec 02:08). One command: `vmm/ci/direct-boot.sh`.
- **Problem:** 17 to 24 s passed before the kernel's first line.
- **Why this way:** first a recorded boot was played back to prove that it can work (`UVM_VMM_KDUMP`, `UVM_VMM_KLOAD`; `003.log` on 51484438707-kboot: 38.8 s against 42.7, one boot each).
  A recording holds Apple's code and one machine's state, so the loader now builds the hand-over itself.
- **Measured:** Apple's kernel 10.3 s (9.9 to 10.8, five of five, `440.log` on 51549538809-kernel). In turns on one Mac 11.4 s over five boots against 22.6 and 26.7 through
  firmware (`044.log` on 51554522371-kboot). With our own kernel 8.2 s against 18.1 to 18.8 and one of 27.7 (`412.log` on 51542450532-kernel).
- **Risks and limits:** it depends on how Apple's kernel expects to be started, which can change with a macOS version. Seen working with macOS 15.8.3's.
- **Turn it off:** `vm-up.sh` without `KCBOOT=1`.

## 13. Machine ID and an empty settings store

- **What and where:** the hand-over includes `/efi/platform system-id` (87c641e, 24 Dec 07:40) and firmware services that act as an empty settings store, NVRAM (53d540d, 07:47).
- **Problem:** Apple's kernel stopped before BSD's start. The public source has no such stop, so our own kernel went on.
- **Why this way:** a dump of all kernel threads showed one waiting for the machine's ID, which macOS builds from `system-id` once a settings store has registered. Ruled out before: processor count,
  memory, the entry address.
- **Measured:** no boot without them; with them a shell at 16.3 s (`042.log` on 51534223624-kboot).
- **Risks and limits:** `direct-boot.sh` makes one ID for each VM and keeps it, so that no two VMs share one. Settings written by the guest are lost.
- **Turn it off:** no switch, and no boot without them.

## 14. Our own network start

- **What and where:** our `net` names the network card, asks for an address and sets the route; `dns` answers name lookups. `vmm/guest/netkey.py` changes two places in Apple's network
  driver, in the loaded copy, so that it accepts our program's entitlement (820a3a5, 24 Dec 06:50; direct boot c51194f, 08:30). `NETKEY`.
- **Problem:** macOS gives the card a name only on Apple's word (configd), and configd needs launchd.
- **Why this way:** before, `net` started configd with a library of ours loaded into it, which took 2 to 9 s. Turning the signature checks off was the other way and was refused.
  `-W` (interrupts by message, without MSI-X) gives the guest its real card address (`027.log` on 51470727310-live).
- **Measured:** network ready 0.3 to 0.6 s after process 1's services start (`125.log` on 51545914872-live, seven boots), against 5.4 to 7.4 s through configd (`122.log` on
  51537969821-live, `plain`, four boots; with the unpacked cache 1.8 to 3.6).
- **Risks and limits:** a few bytes of the loaded driver change; `netkey.py` stops with a message on a kernel it doesn't know. No Bonjour.
- **Turn it off:** `NETKEY=`; `uvm.net=0` for no network at all. It doesn't move the first command, only the network.

## 15. vmnet starts beside the VM

- **What and where:** the VM runs while macOS still makes its network interface. b2149c3, 24 Dec 12:51.
- **Problem:** the VMM waited for the interface before it started the guest.
- **Why this way:** the wait was 104 to 341 ms before the kernel could start, in five starts. With the change it's 0.06 to 0.4 ms, in 35 starts (`marks-*.txt` on 51581846145-kernel, "virtio-net"). Nothing in the guest needs the network that early.
- **Measured:** no comparison found.
- **Turn it off:** `UVM_VMM_VMNET_WAIT=1`.

## 16. The disk says it is an SSD

- **What and where:** the AHCI disk reports itself as solid-state (70c5021, 24 Dec 09:26). The virtio disk needs no such change: macOS already takes it for one.
- **Problem:** for a turning disk the kernel reads up to 1 MB around each page it needs, for an SSD 16 to 128 KB.
- **Measured:** one boot each: 27.7 s against 30.1, and process 1 loaded in 1.87 s against 2.31 (`127.log` on 51545914872-live).
- **Turn it off:** `UVM_VMM_AHCI_ROTATING=1`. Since the disks are on virtio it matters only for the firmware path.

## 17. Timers on time

- **What and where:** the VMM's timer thread is a real-time thread (85796ad, 24 Dec 09:54) and is no longer woken when a timer moves back (5aaa374, 09:33); the emulated clocks keep their stated rate (f6ed927, 07:27).
- **Problem:** macOS may end an ordinary thread's wait up to 1 ms late, and every timer of the guest was that late.
- **Why this way:** found while the VMM was tested on Linux; the reasons are in the commits.
- **Measured:** only together with entry 18 and other fixes of that batch: 9.0 s over five boots (`047.log` on 51554522371-kboot) after 11.4 s earlier in the same session (`044.log`). Not in turns.
- **Turn it off:** `UVM_VMM_TIMER_THREAD=ordinary` for the thread's kind, `UVM_VMM_TIMER_SIGNAL=always` for waking it each time. The clocks' rate has no switch.

## 18. Guest memory lined up with 2 MB pages

- **What and where:** guest memory starts at an address that both sides can map in 2 MB pieces. 4702972, 24 Dec 09:06.
- **Problem:** a large page can back guest memory only where both addresses agree in their low 21 bits.
- **Measured:** on Linux with KVM it cut the cost of memory to a quarter (the kernel's start from 455 to 174 ms together with asking for such pages, `vmm/kernel/linux/BOOT-COST.md` on
  `claude/project-thread-iwph1p`, not checked). On a Mac only in the batch of entry 17. By Apple's public source it doesn't by itself: each stop
  brings in one page of 4 KB, whatever the memory looks like (the kernel thread's reading, `vmm/kernel/FIRST-USE.md` on `claude/own-kernel-e8u16e`). Entry 50 is the way around that.
- **Turn it off:** `UVM_VMM_MEM_UNALIGNED=1`.

## 19. Disks on virtio

- **What and where:** the root disk is a virtio disk, not AHCI. Default since f83774e, 24 Dec 11:10; `DISKDEV` in `direct-boot.sh`, `RECDEV` and `DATADEV` in `vm-up.sh`.
- **Problem:** AHCI takes many register accesses for each request, and each stops the VM.
- **Why this way:** the first tries crashed Apple's driver with a divide error (`029.log` on 51470727310-live); with `-W` it is stable.
- **Measured:** kernel thread: 7.9 s against 8.7 over three rounds (`rows.txt` on 51581846145-kernel, `new` and `ahci`). VMM thread: 13.8, 12.7 and 16.9 s against 14.6 and 16.8 (`052.log` on
  51563823844-kboot), within the spread. The README's "about 0.9 s" is the better of the two.
- **Turn it off:** `DISKDEV=ahci-hd`. `UVM_VMM_AHCI_SLOTS=4` is for AHCI only, see entry 36.

## 20. Page records set up later

- **What and where:** boot arguments `delay_above_gb=1 max_valid_dma_addr=512`. Default since fbd60a6, 24 Dec 12:28; left out with one processor (4d9510d).
- **Problem:** the kernel fills a 56-byte record for every page of memory before anything else. At 4 GB these are 52 MB of first touches.
- **Why this way:** macOS does this itself above 8 GB. The second argument is needed because the first counts only memory above an address. A version in our own kernel (patch 0201) sets up
  even less, but Apple's kernel accepts no limit below 1 GB.
- **Measured:** memory setup 2.8 s against 4.4, averages of 5 and 4 boots, but the first command wasn't sooner by itself: 13.2 s against 12.1, because of `nbuf=1024` in the same set
  (`466.log` on 51563408947-kernel, `args` and `plain`). Together with entries 21 and 22: 6.0 and 6.4 s against 7.8 and 8.3 (`061.log` on 51582079753-kboot); 10.4 against 12.1 over five rounds on slower Macs (`466.log`).
- **Risks and limits:** the first disk driver then waits for 1 GB of records (entry 28 answers that). Locking a lot of memory fails until all records are in. With one processor it makes the start slower.
- **Turn it off:** `BOOT_ARGS` without them.
- **Since then:** with entry 42 only 512 MB are set up at the start, and `UVM_VMM_LOWMEM=512` takes the place of `max_valid_dma_addr=512`.

## 21. `keepsyms=1`: the kernel keeps its symbol table

- **What and where:** a boot argument. Default since fbd60a6, 24 Dec 12:28.
- **Problem:** the kernel gives its symbol table back page by page, each time with a message to every processor. Meanwhile BSD waits.
- **Why this way:** `UVM_VMM_LINKEDIT=0` avoids the same work by leaving the table out from the start. `keepsyms=1` is Apple's own argument and changes nothing in the loaded copy, at the cost of 13.3 MB of the
  guest's memory. Leaving the table out means changing sizes in the headers of the kernel and of every driver, and its first version crashed until those were right (kernel thread's answer, 24 Dec). It stays an option
  where 13.3 MB matters. The two were never compared alone.
- **Measured:** its stage 1.2 s against 2.2 (4 and 5 boots); first command 11.7 s against 12.1, within the spread (`466.log` on 51563408947-kernel, `keep`).
- **Turn it off:** `BOOT_ARGS` without it.
- **State:** replaced by `UVM_VMM_LINKEDIT=0` with entry 42; `direct-boot.sh` puts it back when that is turned off.

## 22. No zeroing of memory that is zero

- **What and where:** one byte in the loaded copy of the kernel, `UVM_VMM_FRESH_MEMORY=1` (d93d2f2, 24 Dec 09:06). Default since fbd60a6, 12:28; `FRESH_MEMORY` in `direct-boot.sh`.
- **Problem:** the kernel zeroes 48 MB of its own tables. A new VM's memory is zero already.
- **Why this way:** first a patch to our own kernel (0202), then found to be a single flag that can be changed in Apple's.
- **Measured:** memory setup 3.2 s against 4.4 (5 and 4 boots), first command 11.7 against 12.1 (`466.log` on 51563408947-kernel, `byte`). With our own kernel 7.6 s against 8.9 (2 and 1 boots, `413.log` on 51542450532-kernel).
- **Risks and limits:** only right when nobody has used the memory. After firmware the kernel panics, so `vm-up.sh` refuses it there. If the place isn't found, the kernel stays as it is and the VMM says so.
- **Turn it off:** `FRESH_MEMORY=0`.

## 23. A shorter driver list

- **What and where:** `UVM_VMM_TRIM=1` with `UVM_VMM_DROP_CLASSES` rewrites the list of drivers in the loaded copy: 0.64 MB in place of 4.33. 4588c2b, 24 Dec 12:08; default since b73e333, 13:30.
- **Problem:** the kernel reads the property lists of all 500-odd drivers, most for hardware that this VM can't have.
- **Why this way:** a smaller collection made with Apple's own tool did the same, but needs Apple's debug kit, which we can't ship (entry 35).
- **Measured:** 7.0 s (6.3 to 7.7) against 8.3 (7.1 to 10.7), six boots each in turns on three Macs (`466.log` on 51581846145-kernel).
- **Risks and limits:** no USB, Bluetooth or Thunderbolt drivers, so no USB passthrough.
- **Turn it off:** `TRIM=0`.

## 24. All processors made before the first one runs

- **What and where:** `create_aps` in `vmm/hv/src/hyperkit.c`. daa4de9, 24 Dec 13:21.
- **Problem:** about 4 of 600 starts crashed on processor 0 at the moment when the VMM made processor 1 (`vmm/kernel/GAINS.md`, not counted again here).
- **Why this way:** it removes that moment. That it was the cause isn't proven.
- **Measured:** one start in `467.log` on 51581846145-kernel shows that it works. No effect on time expected or shown. By the kernel thread's count (not checked) all of 42 starts got ready and 3 Macs were
  lost, about as many as before, too few starts to say anything about a crash that rare.
- **Turn it off:** `UVM_VMM_LATE_CPUS=1`.

## 25. Fewer stops before the disk

- **What and where:** interrupt lines that are masked stop nobody, and the SMC's keys are read ahead. fde4840, 24 Dec 12:56.
- **Problem and why:** a count of the stops up to the disk in the kernel's own start (`vmm/kernel/linux/PCI.md`).
- **Measured:** no comparison on a Mac found.
- **Turn it off:** `UVM_VMM_IOAPIC_ALWAYS=1` for the interrupt lines, `UVM_VMM_SMC_LATE=1` for the keys.

## 26. Boot flags 0x49

- **What and where:** the flags in the hand-over, `kcboot.c`. In `claude/guest-init-zojnqy` first, merged with 2b6efc6, 24 Dec 12:49.
- **Problem:** with 0x79 macOS takes itself for one of Apple's internal machines, and each program looks for library files on the disk: 1066 lookups in place of 27.
- **Measured:** 7.0 s against 7.1 (two boots each, `067.log` on 51591720270-kboot) and 6.7 against 6.4 (`069.log` on 51595218577-kboot): no difference in the first command. Every later program is lighter.
- **Turn it off:** `UVM_VMM_BOOT_FLAGS=0x79`.

## 27. Process 1 without libraries

- **What and where:** a tiny static program (`vmm/guest/pid1.c`) is process 1 and starts `uvm-init`. `PID1=uvm`; 84ceed1, 24 Dec 12:05.
- **Problem:** the library loader of process 1 always looks for about 1000 library files, whatever the boot flags say, and tells later programs the answer. Only process 1 may set it.
- **Why this way:** a snapshot of the system volume would tell the loader the same, but the kernel's tools can't make one here (`154.log`).
- **Measured:** first command 13.4 s against 14.6, and the agent ready 12.7 against 14.1, averages of four boots each in turns on a slow Mac (`164.log` on 51576788335-live, tags 11 to 14). On faster Macs
  6.0 s against 6.4 and 6.7, two boots each (`069.log`), but 8.8 against 7.0 and 7.1 in the session before (`067.log`). A lean, not proof.
- **Risks and limits:** once the first start of a new image never got ready (`153` to `164`), cause unknown.
- **Turn it off:** `PID1=uvm-init` when an APFS image is made. The HFS+ disk always has it.
- **State:** default since b8755f9, 24 Dec 15:10.

## 28. Page records in 16 MB steps

- **What and where:** two constants in the loaded kernel, `UVM_VMM_PAGE_CHUNK=1`. 269e946, 24 Dec 12:05.
- **Problem:** after entry 20 the first driver that wants contiguous memory makes the kernel set up 1 GB of page records at once.
- **Measured:** the root disk is there after 0.52 s against 0.93 (5 and 6 boots); the first command didn't move: 8.2 s against 8.3 (`466.log` on 51581846145-kernel, `chunk` and `new`).
- **Turn it off:** `UVM_VMM_PAGE_CHUNK=0`.
- **State:** default since b8755f9, 24 Dec 15:10. It was in the 3.55 s and 4.0 s sets.

## 29. The last page records 5 s later

- **What and where:** `UVM_VMM_PAGES_LATER=5000` makes the kernel's own thread wait 5 s before it sets up the rest. 8af4321, 24 Dec 10:51; moved by c49ed77, 11:38. bfa11cf (11:57) says that until then it "didn't apply so far".
- **Problem:** after entry 20 this work runs at the same time as process 1's start.
- **Why this way:** 5 seconds were picked, not tuned: process 1 starts 2 to 4 s before the first command. Being late was thought safe, as the kernel sets up pages itself when it runs low (kernel thread's answer, 24 Dec); see the state below.
- **Measured:** with it off and on in turns, four rounds on each of two slow Macs. On one it was faster in all four, 5.8 to 10.1 s against 7.0 to 14.6, and so was the first answer from the web, 7.2 to 13.8 s
  against 9.6 to 17.9 (`075.log` on 51616585864-kboot). On the other, which slowed down a lot in between, it was faster in one of four, and the web in two (`073.log` on 51612275218-kboot).
- **Risks and limits:** for the first seconds the guest has less than 1 GB ready; a program that needs more waits for it. The kernel thread that does this work then becomes the one that frees memory (pageout), so the sleep also puts off
  pageout, the memory compressor and memory warnings (kernel thread's reading of the source, 24 Dec).
- **Turn it off:** `UVM_VMM_PAGES_LATER=` and `UVM_VMM_PAGES_PRIORITY=`, both empty.
- **What was wrong at first:** a program that locks memory (`mlock`) in those first seconds was refused ("Resource temporarily unavailable"), in all four starts with it that locked 1 MB and in none of the nine without it
  (`503.log` on 51620132560-kernel). The kernel counts memory that isn't set up yet as locked. So it was dropped, though it was in the 3.55 s and 4.0 s sets.
- **What solved it:** process 1 raises the limit for locked memory by what is missing until all of it is set up (`raise_limit()` in `vmm/guest/init.c`, a933b5b, 24 Dec 17:07). Since then locking 1 MB right after the first command
  worked in all ten starts with the product's setup, with 3.7 GB counted as locked (`509.log`, `512.log` and `513.log` on 51641235054-kernel). For those seconds a program can lock more than Apple allows.
- **`UVM_VMM_PAGES_PRIORITY=20`:** the work gets a thread of its own that gives way to programs. With it but without the 5 s there was no gain: first command 6.3 to 6.7 s in four starts, against 5.7 to 7.0 in four with neither and
  4.7 to 5.7 in four with the 5 s (`503.log`). So both are set.
- **State:** default since a619130, 24 Dec 20:03, as part of entry 42.

## 30. HFS+ root disk

- **What and where:** `vmm/hostbase/hostfs.c` writes recovery's files into an HFS+ volume; the hand-over names it (`media=UUID`). 0b1238e to 48af1c8, 24 Dec 13:17 to 13:46.
- **Problem:** with APFS the kernel waits for BSD's start, opens a container and looks for a volume group before it has a root.
- **Why this way:** HFS+ is simple enough to write ourselves without mounting anything, the kernel tries it first, and it needs no container. Limits are in `docs/host-base.md`.
- **Measured:** 3.55 s (3.50 to 4.01) against 3.92 (3.78 to 3.97), middle of six boots each in turns; from disk to root 0.26 s against 0.51 in six of six rounds (`007.log` on 51597726132-hostbase).
  Making the disk took 59 s where the APFS image took 237 (`071.log` on 51600046191-kboot).
- **Risks and limits:** Apple treats HFS+ as the old format; a later macOS may not start from it. Layers and data stay on APFS. The disk always has the unpacked cache with the smaller signature.
- **Turn it off:** `ROOTFS=apfs` for `vmm/ci/mkbase.sh`, which makes the base disk.
- **State:** default since b8755f9, 24 Dec 15:10; macOS 26 not tried yet.

## 31. launchd on demand

- **What and where:** `kill -USR1 1` turns process 1 into Apple's launchd in the running VM; connections and commands go on. ffb4b92, 24 Dec 01:18; without a gap since a86a07a, 11:41.
- **Problem:** some programs need launchd's services, most starts don't.
- **Measured:** about 4 s with one job and 12 with all of recovery's (thread's report, not checked). Costs nothing at the start.
- **Risks and limits:** the signal has to come before the program that needs it.
- **Turn it off:** it happens only on the signal.

## 32. Memory size and number of processors

- **What and where:** `MEM=4G CPUS=4` in `direct-boot.sh`.
- **Why this way:** a runner that compiles needs 4 GB, and even 8 cost only about 0.2 s more. 4 processors are what GitHub's Intel runners have, and 2 weren't faster (VMM thread's answer, 24 Dec).
- **Measured:** with today's memory settings 5.5 s with 2 GB (one boot), 6.0 and 6.4 with 4, 6.2 and 6.5 with 8 (`061.log` on 51582079753-kboot). Before them 2 GB saved about 6 s and two processors made no clear difference:
  10.0 s against 14.6 and 18.0, and 13.9 and 17.8 (`058.log` on 51576032300-kboot).

## 33. Commands over vsock

- **What and where:** our agent in the guest answers on a virtio socket (f15aef5, 24 Dec 02:27).
- **Problem:** the serial shell takes one command at a time and keeps the line busy, so entry 6 wasn't possible with it. SSH needs keys and the network first.
- **Measured:** `/usr/bin/true` takes 10 ms, against 46 to 172 over SSH and 300 to 520 on the serial shell (`vmm/guest/README.md`, not checked).
- **More:** the choices of the control channel that don't touch boot time are in [`vmm/guest/DECISIONS.md`](../vmm/guest/DECISIONS.md).

## 34. Our own kernel

- **What and where:** Apple's public kernel source, built by `vmm/kernel/build-xnu.sh`, with our patches. From 24 Dec 02:24.
- **Why it isn't the product's:** the owner's rule of 24 Dec, 13:03 UTC, is to rely on Apple's shipped kernel as far as possible and to use ours to learn what is possible. It isn't faster either:
  5.04 s against 4.82, four boots each in turns (`492.log` and `493.log` on 51597840138-kernel). An earlier lead of 1.0 s (8.8 against 9.8, `440.log` on 51549538809-kernel) is gone with today's settings.
- **What it was good for:** it got past the stop of entry 13 and showed what entries 20 and 22 are worth.

| Patch | What | Measured | State |
|---|---|---|---|
| 0001 | Whole strings to the serial port | 3.7 s with `serial=3` (`305.log` on 51527756360-kernel: shell after 12.0 against 15.7 s, `vmm/kernel/README.md`) | not needed with `serial=0` |
| 0002 | Two functions that Apple's drivers want | nothing to do with time | needed for our kernel |
| 0003 | Gives memory back in runs | none seen, three rounds | replaced by entry 21 |
| 0201 | Page records from 256 MB on set up later | 0.4 to 0.5 s in two boots each (`413.log` on 51542450532-kernel) | replaced by entry 20 |
| 0202 | No zeroing of fresh memory | 1.3 s, two boots (the same) | became entry 22 |
| 0203 | Fixes a rare crash in Apple's source | no effect on time | only in our kernel |

## 35. Tried and dropped

| What | Why it was tried | What happened |
|---|---|---|
| 2 MB pages for guest memory (`UVM_VMM_MEM=superpage`) | the first touch of each 4 KB page is dear | the Mac went silent at both starts with it, and again on 24 Dec (`192-lost-1017.log` on 51555284666-live). Removed with 381223b. One large entry for each 2 MB is the likely cause; it came back as `UVM_VMM_MEM=large` in entry 50 and lost its Mac again |
| The 2 MB pages of the last start made ahead from a list, by two threads (`UVM_VMM_MEM_LIST`, on top of entry 50) | a start uses the same ones each time | 3.00, 4.94 and 3.57 s to the first command against 0.97, 0.96 and 1.39 without the list, and 1.73, 1.88 and 1.86 without 2 MB pages at all (`543-lost4.log` on 51723313648-kernel). One start of an earlier session took 0.90 s (`542.log`, the same). The guess is that both threads search at once and use up the Mac's 2 MB pages sooner |
| `hv_vcpu_run_until` (`UVM_VMM_RUN_UNTIL=1`) | the older call comes back for every first touch | 400 MB of first touches in 33.1 s against 40.5, one run each (commit 5770cbf, not checked); several Macs went silent during VMs with it, cause unknown. Removed with 381223b |
| Touching memory ahead from threads (`prefault`) or extra processors (`warm`) | the work would happen beside the boot | `prefault`: no gain. `warm`: the hypervisor refused the extra processors on the Mac that ran it; 15.4 against 14.6 to 15.7 s (`193.log` to `196.log` on 51555284666-live) |
| A hidden processor of the VMM that uses each guest page once from a low-priority thread (`UVM_VMM_FILL`) | first touches cost 0.12 ms each, one after the other; the work could happen while the guest doesn't ask | the host gives out first touches about one at a time, so it only takes turns with the guest: first command 6.62 s against 6.21 over six starts each, 512 MB used after the start 25.5 against 22.7 s (`082-lost1.log` and `082.log` on 51635485941-kboot); after 60 s of an idle guest it had made 1.5 GB real, and 512 MB then took 18.0 against 18.9 s (`084.log` on 51643710407-kboot). Removed on 24 Dec; hvbench, which would have measured it alone, loses GitHub's Macs |
| The RTC's "update in progress" bit on every other read of register A (`UVM_VMM_RTC_UIP`) | macOS reads register A exactly 993 times a boot, as if waiting for the bit, which our RTC never sets: some 2,000 exits | the guest never came up in three starts out of three; without it 6.56, 3.86 and 3.74 s, 993 reads each time (`090.log` on 51651958564-kboot). A fixed number of reads, so it costs only those exits. Removed |
| The processor's help for the interrupt controller (the "APIC page") | the guest's four processors access their interrupt controllers some 19,000 times up to the first command, and each access stops the VM | GitHub's Macs don't offer it: of the processor's controls that the host allows, those for the APIC page, its registers and x2APIC are missing (`vmx proc2 controls` in `088.log` on 51649490277-kboot). Real Macs may offer it; nobody has looked |
| Page tables that the kernel zeroes at its start left as they are (`UVM_VMM_FRESH_TABLES=1`) | a new VM's memory is zero already, as in entry 22 | 80 pages fewer of 17,569: nothing to see (`515.log` on 51657793070-kernel, one start) |
| A quarter of the page buckets, not an eighth | the smaller table of entry 42 makes reading from memory slower | no difference in three rounds here: first command 2.5 to 4.7 s against 3.3 to 4.5 (`516.log` on 51657793070-kernel). The eighth stays |
| No driver for the clock at all (AppleRTC left out) | the kernel's start waits for it, see entry 46 | the kernel stops before process 1 (`524.log` on 51671074067-kernel, one start) |
| 24 more drivers left out for runners (`vmm/kernel/sets/runner.txt`) | fewer pages at the start | the start stops before the disk (`525.log` on 51671074067-kernel) |
| Waiting processors use the kernel's pages first (`UVM_VMM_AHEAD=FILE`, kernel branch) | GitHub's Macs take 0.11 to 0.13 ms for each page that the guest uses for the first time; a processor that still waits could use them ahead, from a list in the order the kernel needs them | it helped before entry 42: first command 3.49 s against 4.18, averages of three rounds, faster in all (`500.log` on 51597840138-kernel). On today's set, with one processor on a slow Mac, 4.72 s against 3.74, middle of five rounds in turns, slower in four (`533.log` on 51707019342-kernel). The kernel now uses about half as many pages before the other processors start, so there's little left to gain (kernel thread's reading) |
| Fewer settings of the timer (`UVM_VMM_LAZY_TIMER=1`) | each switch between threads sets it, five stops a time | on top of entries 45 and 46 3.54 s against 3.31, middle of five rounds in turns on a slow Mac, faster in two (`527.log` on 51687036025-kernel) |
| x2APIC with timer deadlines (`-x`, `UVM_VMM_TSC_DEADLINE=1`) | three memory accesses for each timer become one register write | two Macs were lost at the third such boot (`058-lost1.log` on 51576032300-kboot, `052-lost2.log` on 51563823844-kboot). The deadlines alone: one good boot, 7.3 s, then the Mac was lost at the next start, which was without them (`496-lost2.log` on 51597840138-kernel). Stopped |
| `nbuf=1024` and `nbuf=4096`, fewer buffer headers | 7 MB less to touch | process 1 took 3.5 s to start with it against 2.1 (`466.log` on 51563408947-kernel, `args` and `plain`), cause unknown. Taken out with 4588c2b. 4096 was slower too: 9.9 and 13.8 s against 5.9 and 7.7, two boots each (`494.log` on 51597840138-kernel, `nbuf` and `best`) |
| A smaller collection through Apple's tool (79 drivers) | less to load and read | 9.8 s against 10.3, five boots each (`440.log`, `chosen` and `shipped`), but it needs Apple's debug kit, which we can't ship. Entry 23 gives more |
| Fewer calls into the hypervisor for each exit | each costs time | 12.5 s against 12.6, five boots each (`051.log` on 51563823844-kboot): nothing |
| Unpacking only the often read parts of the library cache | less disk space than entry 10 | from process 1 to the first command 5.3 s against 4.5 packed and 3.3 unpacked (`122.log` on 51537969821-live) |
| The kernel maps a file while it's still being read (`UVM_VMM_SET=vm_object_copy_delayed_paging_wait_disable=1`) | the library loader waited 168 ms for that in a trace | 1.08 s from process 1's making to the first command, against 1.09 without: middle of five starts each, in turns (`170.log` on 51617151300-live, `map` and `quiet`) |
| Helpers hand the library cache's signature to the kernel (`uvm.warm=32`) | the kernel reads and copies 3.6 MB when it's first asked for | with the row above 1.23 s, slower than without either in four of five (the same, `sign`) |
| A shell that does nothing, started beside process 1 (`uvm.warm=1024`) | the first command's shell would find its memory in use already | first command 2.48 s against 2.35, middle of four rounds in turns, sooner in one (`rows.txt` on 51666170510-live, `shell` and `new`). Taken out with 48b047d |
| The disk's reads asked for by another process beside process 1 (`uvm.warm=64`) | process 1 would go on at once | from process 1's making to the first command 0.63 s against 0.60, middle of five rounds in turns, sooner in three; the whole start 2.46 s against 2.38 (the same, `aside`). Taken out with 48b047d |
| Network, disks and names 150 ms after the agent (`uvm.later=150`) | the first command wouldn't share the processors with them | with both rows above 1.10 s, faster than without any in two of five (the same, `later`) |
| Reading files ahead from process 1, one after the other | the disk would be busy earlier | it moved the work: 27.7 s with and without (`125.log` and `126.log` on 51545914872-live). Taken out with 6e7c7ca |
| launchd's restore mode; launchd with its boot tasks cut | launchd without its long start | slower than our process 1, entry 4 |
| Quieter OpenCore, OpenCore built for one VM (`--minimal`) | the boot loader's share | its log made no difference (`029.log` on 51470727310-live). The direct boot made the rest unnecessary |

## 36. Written, not settled

Off unless set, except those marked "now 42", which became default with entry 42. The first five were compared on one Mac, three or four boots each, with 6.06 s without them (`467.log` and `468.log` on 51581846145-kernel, `best`).

| Switch | What | Measured |
|---|---|---|
| `UVM_VMM_LOWMEM=512`, now 42 | less memory below 4 GB, so that fewer page records are needed at once | memory setup 1.16 s against 1.50; first command 6.6 s |
| `UVM_VMM_EARLY_CLASSES=AppleAPFSContainerScheme` | APFS doesn't wait for BSD | 6.8 s: no gain. Not needed with HFS+ |
| `UVM_VMM_DEFAULTS` | smaller tables for files and events | 6.8 s with `UVM_VMM_DROP_DRIVERS` for one disk format: no gain |
| `UVM_VMM_SMALL_RTC=1` | 128 bytes of clock memory in place of 256 | 8.0 s: slower, and the smaller size once made Apple's driver crash |
| `UVM_VMM_LINKEDIT=0`, now 42 | in place of `keepsyms=1`, entry 21 | only together with entries 23 and 28: 7.0 s, the same as entry 23 alone |
| `UVM_VMM_READ_NOW=128` (kernel branch), now 42 | disk reads up to 128 KB are answered at once and not by another thread; a start makes about 270, one after another | agent ready after 3.45 s against 3.68, faster in three of three; first command 3.89 against 4.12, faster in two of three (`501.log`, the same) |
| `preheat_min_bytes` up to 256 KB, with `UVM_VMM_FAST_IPI=1` (kernel branch), now 42 | the kernel reads more around each page it needs; fewer stops for a message between processors | first command 4.49 s against 4.75, four rounds, faster in two: not clear (`499-lost3.log` and `499.log`, the same) |
| `nbuf=2048`, with process 1 raising the number again (`kern.maxnbuf`, `raise_buffers()` in `vmm/guest/init.c`) | headers for 2,048 disk buffers at the start and not 21,000: 1,446 pages fewer | default since entry 42. Without the raise a second walk over all files took 7.0 and 6.5 s against 3.8; with it 3.9 and 3.7 (`511.log` on 51641235054-kernel) |
| `UVM_VMM_AHCI_SLOTS=4` | smaller AHCI disks | not compared |
| `UVM_VMM_CFG_MEM=1` | the guest reads the PCI bus's settings from memory, without a stop | no gain: 1.78, 1.79, 1.92, 1.96 s with it against 1.77, 1.79, 1.93, 1.96 without, in turns on one Mac (`096.log` on 51667413330-kboot); about 500 config reads a start were too few to matter |
| `UVM_VMM_SET=vm_page_bucket_count=131072`, now 42 | a table of 0.5 MB in place of 4 to find an object's pages | alone 8.1 and 7.3 s against 5.9 and 7.7, two boots each: not clear (`494.log` on 51597840138-kernel, `hash` and `best`) |
| The last with `UVM_VMM_LOWMEM=512`, `UVM_VMM_PAGE_CHUNK=1` and `UVM_VMM_LINKEDIT=0`, without `max_valid_dma_addr` and `keepsyms` (`more`) | everything that saved time in its own stage | 6.3 s against 7.3 for today's shorter driver list (`trim`), four rounds in turns, faster in 3 of 4. The answer from the web came no sooner, 9.3 s in both (`495.log` on 51597840138-kernel) |

## 37. Process 1 asks for files ahead and copies itself

- **What and where:** process 1 asks the disk at once for everything that a start will read (`F_RDADVISE`, a list for each macOS build in `vmm/guest/warm`), and three helpers read it on processors that are idle. The
  services are copies of process 1, not programs of their own. On the branch `claude/guest-init-zojnqy`: 470f394, 24 Dec 15:14, and 2b54aa3, 16:08.
- **Problem:** each page that a program meets first is a wait of about 2 ms for the disk, one after the other, and each new program costs the library loader's start.
- **Why this way, risks:** in [`vmm/guest/DECISIONS.md`](../vmm/guest/DECISIONS.md).
- **Measured:** from process 1's making to the first command 1.09 s against 1.46, middle of four rounds in turns, faster in all four (`rows.txt` on 51617151300-live, `mix` and `old`, rounds 21 to 24). The time of the whole start didn't
  show it: 5.0 s against 4.1, as this Mac's starts differ by seconds.
- **Turn it off:** boot arguments `uvm.fork=0` and `uvm.warm=0`.
- **State:** default. The list is shorter since entry 43.

## 38. Name lookups without libnetwork

- **What and where:** one byte in the library cache of the HFS+ disk, changed when the disk is made (`quiet_lookup()` in `vmm/hostbase/hostfs.c`). On `claude/guest-init-zojnqy`: 2b54aa3, 24 Dec 16:08.
- **Problem:** the first name lookup loads 212 libraries, 20 MB, to wake a VPN and for networks without IPv4, before it asks anything.
- **Why this way, risks:** in `vmm/guest/DECISIONS.md`. A VPN that starts by name won't work, and an image with the change isn't meant for a registry; it says so in its `image.json`.
- **Measured:** the first answer from the web after 5.13 s against 7.34, middle of six rounds in turns, sooner in five of six. The lookup itself takes 0.03 s against 1.2 to 1.7 (`169.log` on 51617151300-live, `quiet` and `apple`).
  Again with entry 42's setup: 4.55 s against 5.72, middle of six rounds in turns, sooner in five of six. A lookup took 0.03 to 0.07 s against 1.1 to 1.3 (`192-lost1.log` and `192.log` on 51666170510-live).
  The first command doesn't change: 3.28 s against 3.35 there. An earlier series had it slower from process 1 on, 1.17 s against 0.99; the later one shows 0.83 against 0.80, which is within the spread.
  Both sides gave the same results for names with IPv4, with IPv6 only, unknown names and a server that doesn't answer.
- **Limit for registries:** an image that is pushed must never have the change, as it alters a file of Apple's. Each Mac makes it for itself when it makes the disk.
- **Turn it off:** `LIBNETWORK=1` when the disk is made.
- **State:** default.

## 39. One program to start a prepared VM

- **What and where:** `uvm-start` (`vmm/tools/uvm-start.c`) does what `direct-boot.sh` does for a VM whose files are ready, without a shell. 245a208, 24 Dec 16:21. The `uvm` tool can do the same later.
- **Problem:** the script and `sudo` take time before the VMM starts: 0.41 and 0.88 s for `direct-boot.sh` with nothing to start, with and without network, on a slow Mac (`077.log` on 51619891087-kboot), about 0.15 s in the kernel
  thread's budget on a quick one.
- **Measured:** from the command to the VMM's start 30 against 127 ms on a slow Mac; first command 6.12 against 5.95 s over three starts each, which is noise (`079.log` on 51623811408-kboot).
- **Turn it off:** use `direct-boot.sh`.
- **State:** kept as the uvm tool's way to start a VM (events on a descriptor, exit codes, `DISKS`). A VM that isn't prepared is handed to `direct-boot.sh`.

## 40. No exit at each PAUSE

- **What and where:** `direct-boot.sh`, `uvm-start` and `vm-up.sh` no longer pass `-P`. 24 Dec. `PAUSE_EXIT=1` brings it back.
- **Problem:** with `-P` every PAUSE in the guest's spin loops left the guest, and the VMM only counted it and went back: 5,500 to 23,500 such exits before the first command, of some 70,000 in all (084, 088).
- **Measured:** first command 4.74, 4.49 and 4.59 s without against 5.71, 4.57 and 9.63 s with, in turns on one Mac (`088.log` on 51649490277-kboot). The slowest start had the most PAUSE exits.
- **Turn it off:** `PAUSE_EXIT=1`.
- **State:** default.

## 41. Interrupt routes for slots 9 to 30

- **What and where:** the SSDT gets `APR2`/`PPR2` with slot N's INTA on GSI 16 + (N - 1) % 8, and the DSDT's `_PRT` returns them (`acpitbl_routes()` in `acpitbl.c`, `pci_lintr_route()` in `pci_emul.c`). 559a070, 24 Dec.
- **Problem:** the DSDT routed slots 1 to 8 only, so a third disk (slot 9 and on) got no interrupt and macOS left it unregistered (Xcode thread, `506.log` to `509.log` on 51629418427-xcode).
- **Measured:** the base and eight more disks, one read-only: /dev/disk0 to disk8, all registered (`088.log` on 51649490277-kboot). Not a speed change.
- **State:** default.

## 42. The kernel thread's product setup by default

- **What and where:** `direct-boot.sh` and `uvm-start` set these unless the caller does, each one empty to turn it off. 24 Dec.
  - `UVM_VMM_KEXTS`: only the 86 bundles of `vmm/kernel/sets/product.txt` and what they need, so 132 kexts stay out (`kexts.txt` beside the program wins, for a package that has no source tree).
  - `UVM_VMM_LINKEDIT=0`: the collection goes in without `__LINKEDIT` and the VMM does its fixups; `keepsyms=1` leaves the boot arguments.
  - `UVM_VMM_LOWMEM=512`: page structs for 512 MB at the start, the rest later; `max_valid_dma_addr=512` leaves the boot arguments.
  - `UVM_VMM_SET`: an eighth of the page buckets (`vm_page_bucket_count=131072`) and reads of 256 KB at a page fault (`preheat_min_bytes`).
  - `UVM_VMM_FAST_IPI=1`, `UVM_VMM_READ_NOW=128`.
  - `UVM_VMM_PAGES_LATER=5000` with `UVM_VMM_PAGES_PRIORITY=20`: the rest of the page structs 5 s on, by a thread that gives way.
  - `nbuf=2048` in the boot arguments: 2,048 disk buffers at the start, and process 1 raises `kern.maxnbuf` to the number the kernel would have chosen (`raise_buffers()` in `vmm/guest/init.c`), so a long job keeps its speed (`511.log`: a second walk over all files 3.9 and 3.7 s against 3.8 with all buffers).
  - The VMM goes on after a page fault of the guest's that hits one of its own threads (the kernel thread's b6507f7), which ended some starts of this set with a SIGSEGV.
- **Problem:** the guest touches some 26,700 pages before the first command and the host hands them out one at a time at 0.11 to 0.13 ms; the setup saves about 6,900 of them, and the start of BSD and the memory setup take half as long.
- **Measured:** by the kernel thread, median 3.62 against 5.31 s over seven starts on two Macs (`505.log` on 51620132560-kernel); 1.92 to 2.80 s with the product's list on a quick Mac (`512.log` on 51641235054-kernel). Through plain `uvm-start` with no switches (before `nbuf=2048`): 2.27, 2.44, 2.46, 3.03 and 3.77 s from the VMM's start, median 2.46 (`092.log` on 51660402005-kboot); with `nbuf=2048`, on a slower Mac that slowed during the session, 2.63 to 4.72, median 3.60, and 2.42 to 7.54 with a read-only layer (`094.log` on 51664709093-kboot). In turns on one quick, steady Mac, the default with and without `nbuf=2048`: 1.77, 1.78, 1.79, 1.79 s against 1.92, 1.93, 1.96, 1.96, faster in 4 of 4 (`096.log` on 51667413330-kboot).
  Each piece's own count of pages is in [`vmm/kernel/BUDGET.md`](../vmm/kernel/BUDGET.md).
- **Risks and limits:** a driver that was left out stays out until the VM starts again. [`vmm/kernel/KEXTS.md`](../vmm/kernel/KEXTS.md) says what stops working without each group; a VM with a window needs `sets/window.txt`, which hasn't been started yet.
  Reading a file that is in memory takes about twice as long with the smaller table of page buckets (200 MB in 0.037 to 0.054 s against 0.018 to 0.035, the kernel thread's figure, not checked).
- **Turn it off:** set the variable to nothing, for instance `UVM_VMM_KEXTS=` for every bundle of the collection.
- **State:** default.

## 43. Hashes for the code only, and a shorter list to read ahead

- **What and where:** two changes to the image, c4df134, 24 Dec 20:13. The library cache's signature has hashes only up to the end of the code, 2.9 MB in place of 4.3 (`code_pages()` in `vmm/hostbase/hostfs.c`, `vmm/recovery/resign.py`).
  And the list of files that process 1 asks for ahead (entry 37) names only pages that a start really used, 7.2 MB in place of 16.5 (`vmm/ci/warmlist.sh`).
- **Problem:** the kernel reads the whole signature before the first program with libraries runs, and uses new memory for it twice. The old list held everything that was in memory after a start, also what the kernel had only read
  around the pages it needed.
- **Why this way:** a signature in two parts, the large one handed over later, saved about the same but needs a boot argument that loosens the kernel's checks, and more code ([`vmm/guest/DECISIONS.md`](../vmm/guest/DECISIONS.md)). Entry 47 does it without that argument since.
- **Measured:** five rounds in turns, middle values: first command 3.33 s against 5.31 with neither, faster in four of five; from process 1's making to the first command 0.58 s against 1.07, faster in all five (`rows.txt` on 51646760006-live,
  `both` and `all`, rounds 151 to 155). The hashes alone: 0.72 s from process 1, faster in four of four. The list alone: 0.90 s, faster in two of four. The 2 s in the whole start are mostly this Mac's spread; the
  half second from process 1 on is the change. An earlier comparison of the hashes alone had shown no gain.
- **Risks and limits:** damage to the data part of the library cache isn't noticed any more when a page is read. An image from a registry is checked as a whole. The list belongs to one macOS build.
- **Turn it off:** when the image is made, `CACHE_HASHES=all`, and `WARM=` with the old list (`vmm/kernel/sets/warm-before.txt`).
- **State:** default.

## 44. The agent starts bash itself

- **What and where:** when a command asks for `/bin/sh`, the agent starts `/bin/bash` under that name (`shell_itself()` in `vmm/guest/agent_exec.c`). On `claude/guest-init-zojnqy`: 48b047d, 24 Dec 21:52.
- **Problem:** Apple's `/bin/sh` is a small program that only looks up which shell to use and starts that one, so each shell command started two programs.
- **Measured:** from "agent ready" to the end of a first `true` in a shell 0.06 s against 0.12, middle of five rounds in turns, sooner in all five (`rows.txt` on 51666170510-live, `bash` and `new`, the last rounds 161 to 165). That
  series asked for `/bin/bash` by name; the agent doing it by itself hasn't been timed yet.
- **Risks and limits:** none known. If the Mac's setting for `/bin/sh` names another shell, Apple's program runs as before. Commands that aren't shell commands don't change.
- **Turn it off:** no switch.
- **State:** default on that branch.

## 45. The kernel kept ready for the next start

- **What and where:** `UVM_VMM_READY` (`vmm/hv/src/lib/firmware/ready.c`; 500f4b6, 24 Dec 21:39, one file for each set of settings since e0269c0). The VMM keeps the kernel as it leaves it in the guest's memory, about 51 MB, and the
  next start maps that file in place of the memory, privately. With `1` the files lie beside the kernel collection, so VMs whose folders are new each time find them; with `DIR/` they lie in DIR.
- **Problem:** each start copied the same collection, shortened its lists and changed the same places: 0.16 to 0.33 s of the VMM's time.
- **Why this way:** nothing of a running system is saved, only what the VMM prepares before the kernel runs, so each start is still a cold one. Everything of one VM is written after the mapping, new at each start: the machine ID, the kernel's random
  seed, the memory map, the boot arguments and the time. No VM can write to the file, and two first starts at once each get a whole one.
- **Measured:** middle of five rounds in turns: first command 2.90 s against 3.42, faster in all five. The kernel is prepared 0.04 to 0.07 s after the VMM's start against 0.18 to 0.48 (`523.log` on 51671074067-kernel). So 0.15 s of the half
  second is the VMM's work on most starts; the rest is unexplained or this Mac's spread.
- **Risks and limits:** a file is named by everything that its content depends on: size and times of the collection, the kexts file and the VMM, both memory sizes, and the settings that change the loaded kernel. A new setting of that kind has to be added
  to `ready_key()` in `kcboot.c`, or a start takes a file made with another value. With a new name the file is made again, and such a start is no faster (`522.log`, where each start had a copy of the collection of its own: 3.7 s against 3.9,
  faster in three of five). The four files used last are kept. They hold Apple's kernel, so they stay on the Mac that made them and never go into an image, a release or a log.
- **Turn it off:** `UVM_VMM_READY=`.
- **State:** open, off by default since 0b1d8d5, 24 Dec 23:09. The kernel thread wants it as a default. But in the VMM thread's session the Mac was lost at the second start, the first one that mapped the file (`098.log` on 51678303673-kboot).
  In the kernel thread's sessions more than 15 such starts went well, and GitHub's Macs are lost without it too, so the cause isn't known. In `100.log` (51689845087-kboot) it mapped its file at 4 GB, 2 GB, 8 GB and with one processor, 7 starts, each with its own machine ID and boot session and the clock right; the second ready start was 2.13 s. Then the Mac was lost after the second start with one processor, around the first with two, which would have mapped the file too.
  So it stays off on GitHub's Macs, and it is to be tried on a physical Mac.
- **On a quick Mac it saves nothing:** 2.83 s with the kept kernel against 2.78 without, middle of four rounds in turns on a Mac whose starts differ by more than a second. The kernel's first write to each mapped page
  costs what the VMM saved, the kernel thread thinks. Two ways round that, tried in the same rounds and no default: copy the pages that the kernel writes beforehand (`UVM_VMM_READY_HOW=own`), 3.61 s, middle of three; or read
  the whole file in place of mapping it (`whole`), 2.60 s, middle of three (`529-lost3.log` on 51687036025-kernel, first round left out). Neither is clear of the spread.

## 46. Eight smaller cuts in the kernel's start

- **What and where:** switches of the VMM (`kcboot.c`) and boot arguments, 24 Dec from 20:54. All change only the loaded copy of the kernel.

| Switch | What | Why | State |
|---|---|---|---|
| `UVM_VMM_CLOCK_LATER=1` | the kernel doesn't wait for the clock's driver; process 1 sets the time from the boot argument `uvm.clock`, which the VMM adds | the driver reads its chip about 1,500 times before it is ready, and each read stops the VM twice | chosen |
| `UVM_VMM_KEEP_KLD=1` | the start's own code, 320 KB, stays in memory | giving it back sends every processor a message for each page | chosen |
| `UVM_VMM_FRESH_PANIC=1` | 1 MB kept for a panic isn't zeroed | a new VM's memory is zero already | chosen |
| `UVM_VMM_WHOLE_NEST=1` | the library cache's region ends after 31 GB, not at 32 GB less 32 MB | the odd end takes 496 page tables that stay empty; the cache ends within 9 GB | chosen |
| `lq_nslots=2` | two log buffers for each processor, not nine | about 260 pages fewer | chosen |
| `nbuf=1024` | half of entry 42's disk buffers | fewer to set up; process 1 raises the number again | chosen |
| `mbuf_pool=64` | a smaller pool of network buffers | a 32nd of the pool is written at the start | dropped: it stands a heavy network load, but saves no time |
| `UVM_VMM_LOWMEM=256` | page records for 256 MB at the start, not 512 | the rest is set up later, as in entry 29 | dropped: 600 pages fewer, but no time saved |

- **Measured:** middle values of starts in turns, first command from the VMM's start (on 51671074067-kernel unless it says otherwise):

| Session | Without | With | |
|---|---|---|---|
| `521.log`, a slow Mac, five rounds | 3.99 s | 3.54 s | without `UVM_VMM_WHOLE_NEST` and `UVM_VMM_LOWMEM`; faster in four |
| `524.log`, an ordinary Mac, five rounds | 4.65 s (2.96 to 7.07) | 2.93 s (2.73 to 3.47) | without `UVM_VMM_LOWMEM`, with entry 45; faster in all five |
| the same | 4.65 s | 2.92 s (2.69 to 6.12) | all eight, with entry 45; faster in four |
| `524-lost3.log`, another ordinary Mac, four rounds until the Mac was lost | 3.19 s | 3.48 s (2.44 to 4.18) | all eight, with entry 45: **slower**, faster in two of four |
| the same, three of its rounds | 3.30 s | 3.02 s | without `UVM_VMM_WHOLE_NEST`, `UVM_VMM_LOWMEM` and entry 45; faster in two |
| `529.log` on 51687036025-kernel, a quick Mac, five and four starts | 2.09 s | 2.12 s | the chosen six with entry 45: **no difference** |
| the same, four starts | 2.09 s | 2.14 s | with `mbuf_pool=64` as well |
| `100.log` on 51689845087-kboot, plain `uvm-start`, five rounds | 3.29 s (2.90 to 5.38) | 2.81 s (2.44 to 3.46) | the chosen six alone, without entry 45 and `mbuf_pool=64`; faster in four |

  So the gain isn't the same on every Mac, and the 1.7 s of `524.log` come mostly from two very slow starts of the defaults: the three quick ones took 2.96 to 4.65 s. The chosen six alone, without entry 45 and `mbuf_pool=64`, were timed in `100.log`: faster in four of five rounds, though two of that session's starts with today's defaults fell into a slow stretch of the Mac (5.38 and 4.91 s, first use of a page 2.5 to 3.8 µs). The guest's clock was within two seconds of the host's in every start.
  The step in which the start's code goes back takes 0.21 to 0.37 s with them against 0.34 to 1.36 (`521.log`), and the time in the VM is right to the second.
  Pages used up to the first command, one start each: 16,780 with the first set, 15,848 with `UVM_VMM_WHOLE_NEST` too, 15,258 with the first set and `UVM_VMM_LOWMEM=256`.
- **Earlier try:** four cuts without the clock's one showed no clear gain, 3.12 s against 3.28 (`515.log` on 51657793070-kernel), because the start then waits for the clock's driver.
- **`mbuf_pool=64` under load:** eight downloads of 400 MB at once took 27 and 31 s with it (`528.log` on 51687036025-kernel) and 31 s without, and 40 of 20 MB and four uploads came through too. In the first try three of eight downloads never connected
  (`526.log`, the same). That wasn't the setting: the first start of the next session, without it, had to wait 67 s to connect as well, and the test's own server had a queue of only five connections.
- **Tried on top:** the VMM gives the kernel its first time too, which so far works in our own kernel only, entry 51.
- **Risks and limits:** `UVM_VMM_CLOCK_LATER` needs a disk whose process 1 knows `uvm.clock`, or the VM's clock starts in 1970.
- **Turn it off:** each variable set to nothing; `BOOT_ARGS` for the boot arguments.
- **State:** the six marked chosen are the default of `direct-boot.sh` and `uvm-start` since 25 Dec, 00:45.

## 47. The library cache's signature in two parts

- **What and where:** the image's library cache shows the first program a signature of one page. Process 1 hands the kernel the full one of entry 43 after the first command, 2 s after the start at most (`CACHE_HASHES=later` in `vmm/hostbase`,
  `sign_rest()` in `vmm/guest/pid1.c`). Until the agent first calls, the VMM keeps one check of the kernel off in memory, the one that a single signature covers the whole cache (`cache_check_off()` in `kcboot.c`).
  On `claude/guest-init-zojnqy`: 9429d43, 25 Dec 01:13.
- **Problem:** reading the full signature costs some 1,450 first uses of a page before the first program runs.
- **Why this way:** the boot argument `cs_enforcement_disable=1` turns the same check off for the VM's whole life and, in Apple's public source, also allows any signature. So the VMM turns off only this one check, and only before any command runs.
- **Measured:** from process 1's making to the end of the first command 0.48 s against 0.76, middle of nine rounds in turns, faster in eight. From the VMM's start 2.10 s against 2.44, faster in seven (`rows.txt` on 51684846461-live, `later` and `new`, rounds
  251 to 259). In each start the check was on again at the first command, and a program with a broken signature was killed (`206.log`, the same).
  With the defaults and nothing set, on another Mac: 3.10 s against 3.77, middle of four rounds in turns, faster in three; 64 commands after the switch to launchd all ran (`207.log` on 51700608396-live).
  With entry 49's change, which it needs, on two slower Macs and a third that was lost after one round: from process 1 to the end of the first command 0.95 s against 1.13, middle of twelve pairs in turns, faster in eleven, 0.16 s in the middle.
  From the VMM's start 2.66 s against 2.87, faster in nine, 0.18 s in the middle; what comes before process 1 varies more than that from start to start
  (`new` and `code` in `234-lost3.log` and `238.log` on 51727728503-live, rounds 1 to 5 and 1 to 6, and round 1 of `238.log` on 51723695857-live; round 0 warms up and doesn't count).
- **Risks and limits:** such an image needs a VMM from 9429d43 on that starts the kernel itself, so not an older one and not the firmware path. An image with one signature starts under the new VMM as well (`207.log`, `mixed`, one start).
  Until the full signature is there, a program that maps the library cache anew is refused. Pages without a hash end more programs than first thought: this entry said that only those marked
  `CS_ENFORCEMENT` were hit, but it's all that are marked `CS_KILL` or `CS_HARD`, many of Apple's among them. Entry 49 is the answer to that. More in [`vmm/guest/DECISIONS.md`](../vmm/guest/DECISIONS.md).
- **Turn it off:** `CACHE_HASHES=code` when the image is made, and `UVM_VMM_CACHE_LATER=0`.
- **State:** decided on 25 Dec, 10:37: with entry 49 it's the default after release 0.0.7. Until then the uvm tool makes its images with one signature (`CACHE_HASHES=code`). The scripts in `vmm/hostbase` make two already.

## 48. The code signing driver is off

- **What and where:** the VMM adds the boot argument `amfi_get_out_of_my_way=1` (`faster_arguments()` in `kcboot.c`), which turns off macOS's code signing driver, AMFI. On `claude/guest-init-zojnqy`: 42b92a9, 25 Dec 02:40.
- **Problem:** with the driver on, a program signed by a developer, such as the `node` that GitHub's runner brings, is killed unless Apple's launchd runs with `amfid`, `trustd` and `dirhelper`. Bringing those up takes seconds.
- **Why this way:** the decision below allows it, as speed comes first and a switch brings it back. `amfi_allow_any_signature=1` loosens less, but wasn't measured.
- **Measured:** `node --version` answered 8.0, 13.7 and 6.9 s after the VM's start against 14.0, 13.5 and 17.6 through launchd with the driver on: middle 8.0 against 14.0, three starts each in turns on a slow Mac (`209.log` on 51700608396-live).
  The start itself gets no faster: twelve rounds in turns, faster in seven, the same on average (`208-lost1.log`, `208-lost2.log`, `209-lost3.log` and `210.log`, the same; `amfi` or `now` against `now` or `on`).
- **Risks and limits:** any program runs, whoever signed it and whatever entitlements it claims, so a job can pass here and fail on a normal Mac. `codesign -v` fails in the guest without launchd, with the driver on or off, and with launchd it
  didn't end within 25 s for a developer's program (`208.log`); the guest thread is looking into it.
- **Turn it off:** `UVM_VMM_AMFI=1`, or `UVM_VMM_SECURE=1` with the others.
- **State:** default from the release after 0.0.5 on.

## 49. Library code without a hash yet ends no program

- **What and where:** the VMM changes one byte of the loaded kernel, so that the map of the shared region, where the library cache lies, doesn't enforce signatures (`pages_before_their_hash()` in `kcboot.c`), and tells process 1 so with `uvm.hold=0`.
  On `claude/guest-init-zojnqy`: 19cd878, and 692d78f of 25 Dec 07:26, which finds the place in Apple's own build. Not merged here yet.
- **Problem:** with entry 47, library code has no hash until the second part of the signature arrives, 0.2 to 0.3 s after the first command by the guest thread's count, 0.5 to 1.6 s with a whole macOS's cache.
  The kernel judges each such page by that one map, and ends any program marked `CS_KILL` or `CS_HARD` that uses it, whether AMFI is on or off (entry 48).
- **Why this way:** holding commands until the second part is there (`uvm.hold=1`) is safe too, but gives back what entry 47 saves. Letting the kernel take every bad page (`cs_invalid_page`) would also let changed code run.
- **Measured:** 33 programs at once as the first command, 23 of them with one of the two marks. With the change none of the 23 was killed in **20 of 20 starts** (`new` in `233.log`, `234-lost4.log` and `237.log` on 51723695857-live:
  three, six and eleven). In 17 of these the hashes came only after all 33 had answered, in the other three while they ran. Without the change all 23 were killed (`kill-31` in `234-lost4.log`), and with commands held none in three starts.
  Holding commands instead costs 0.13 s from process 1 to the first command, middle of five pairs, slower in all five, and 0.30 s from the VMM's start, slower in four (`hold` and `new` in `234-lost3.log` on 51727728503-live, rounds 1 to 5).
  Entry 47 has the times against one signature.
- **Risks and limits:** a library page that has no hash at all isn't noticed. One that differs from its hash still ends the program, by the thread's account. With a kernel that the VMM doesn't know it says so, and commands wait.
- **Turn it off:** `UVM_VMM_KILL_UNSIGNED=1`, or `UVM_VMM_SECURE=1` with the others; commands then wait for the second part.
- **State:** decided on 25 Dec, 10:37: with entry 47 the default after release 0.0.7.

## 50. Guest memory from the Mac's 2 MB pages

- **What and where:** the VMM takes guest memory in blocks of 2 MB of the Mac's memory, each at the first use of anything in it (`vmm/hv/src/lib/vmm/vmm_mem.c` on `claude/own-kernel-e8u16e`, 25 Dec; not merged here). The kernel thread's reasons are in `vmm/kernel/FIRST-USE.md` there.

| Setting | What it does | State |
|---|---|---|
| `UVM_VMM_MEM=blocks` | the VMM looks for the blocks itself. They lie 1 MB off, so that the VM's tables hold 512 small entries for each and none for 2 MB | dropped: 0.6 to 1.1 s faster in 548 too, but it lost two Macs, in `543-lost4.log` and most likely in `548.log`. `uvm-mem` hasn't lost one in 18 starts |
| `UVM_VMM_MEM_KEEPER=1`, with `uvm-mem MB` running | a process takes the blocks early, lends each to one VM at a time and clears it once that VM's process has ended | open, by choice only |
| `UVM_VMM_MEM_REST=MS` | a thread makes all other blocks, from MS after the start on | dropped with `blocks`: 1.80, 1.00 and 1.33 s with 500 (`548.log`), no better than without |
| `UVM_VMM_MEM=large` | one entry for 2 MB in place of 512 | dropped: each trial lost its Mac, the last one today (`545.log` ends after its first lines) |
| `UVM_VMM_MEM_LIST=FILE` | blocks made ahead from a list | dropped, entry 35 |

- **Problem:** on GitHub's Macs, which are VMs themselves, each first use of a 4 KB page stops the VM, and a start uses some 19,500 pages. Finding the memory is the small part, the stop the large one. With a block, 512 pages share one stop.
- **Measured:** first command from the VMM's start, starts in turns; `new` is `direct-boot.sh` as on that branch. All logs are on 51723313648-kernel.

| Mac | `new` | With 2 MB pages | Log |
|---|---|---|---|
| quick, `blocks` | 1.73, 1.88, 1.86 s | 0.97, 0.96, 1.39 s | `543-lost4.log` |
| quick to average, `blocks` | 2.22, 2.38 s | 1.10, 1.75 s | `548.log` |
| average, `uvm-mem` | 2.24, 2.14, 2.39 s | 1.16, 1.00, 1.06 s | `543.log` |
| quick to average, `uvm-mem`, ten starts | none beside it | 0.92 to 1.96 s, middle 1.36 | `546.log` |
| average, `uvm-mem`, each start followed by a job | 3.11, 2.75 s | 2.26, 2.60, 1.32 s | `543.log` |

  The ten starts of `546.log` were to compare two settings that turned out the same. Their two halves have middle values of 1.23 and 1.57 s, so with five starts each a difference of 0.3 s says nothing.
  The job (1,000 MB used for the first time, 12 C files compiled) took 23.5, 25.7 and 15.2 s with `uvm-mem` against 62.5 and 45.9 (`543.log`).
- **Risks and limits:** a Mac runs out of 2 MB pages. After some 25 minutes of use it had about 100 left, and each search that finds none takes 0.8 s. The start then took 12.6 to 15.8 s against 1.9 and 2.4 of `new`, and the job, whose compile failed, 35 to 37 s against 27
  (`542.log`, with the list of `UVM_VMM_MEM_LIST` too). Since then the VMM uses ordinary memory after the first search in vain, which nobody has tried on a used Mac.
  A block counts in full on the Mac even if the guest uses one page of it. `uvm-mem` keeps its memory from the Mac as long as it runs, VM or not, and has 18 starts behind it.
- **Isolation between VMs:** `uvm-mem` hands memory from one VM to the next, so clearing it is what keeps them apart. By its description it takes a block back only after macOS says that the VM's process has exited, and clears it before it lends it again. In `547.log` a process filled 512 blocks
  and was killed, and the next one found only zeroes, ten times in ten. The test was then proven (kernel thread's report): with clearing switched off it caught 620 of 625 blocks, with it 0 of 3,118 held anything from VM to VM, also after `SIGKILL`, on macOS 15 (`555.log`, `556.log` on 51785132709-kernel) and 26 (`001.log`, `002.log` on 51799265674-kernel26).
- **Turn it off:** it's off unless `UVM_VMM_MEM` is set.
- **Slow Mac, in turns:** middle 1.76 against 4.37 s over seven pairs, worst 6.43 against 10.85, faster in 6 of 7 (`554.log` on 51785132709-kernel, report).
- **macOS 26:** it got only 0 to 194 MB there. With 170 MB or more the middle was 2.10 s in 13 starts, plain memory took 3.71 to 7.42 in 9, but not in turns, so that isn't a comparison.
- **Lost Macs:** three in 100 starts, after 16 to 17 VMs of their sessions. Cause unknown.
- **Beside it, without a gain that can be told from chance:** the kernel's first time from the VMM (`kcclock.c`), and `slide` with `hcalls=0` (`552.log` on 51777344050-kernel, five starts each).
- **State:** open, `uvm-mem` only. It isn't meant for a physical Mac, where a page costs far less (the kernel thread's estimate).

## 51. Four small cuts not timed on a Mac yet

All on `claude/own-kernel-e8u16e`, 25 Dec, for the loaded copy of the kernel. None is a default here. The starts that were to time the slide and `hcalls` never ran, as the test script garbled their names.

| Switch | What | Why | Known so far |
|---|---|---|---|
| `UVM_VMM_CLOCK_LATER=1` does more; `UVM_VMM_CLOCK_ASK=1` for as before | the VMM also gives the kernel its first time | after the two waits that entry 46 takes out, the kernel still asked for the time, and in one trace waited 0.15 s for the clock's driver | **no effect in Apple's kernel**: the VMM finds no place there to change and says so (`546.log` on 51723313648-kernel), so the wait stays. It works in our own kernel only. dcf0550 |
| `UVM_VMM_SLIDE=0` | the kernel doesn't go over the headers of all kexts to add its slide | the slide is 0 (S4), so this adds nothing to anything | not timed on a Mac. On Linux with our own kernel 406 ms against 408, so nothing there (the kernel thread's account). 8227af7. It has to go if the kernel ever gets a random address |
| boot argument `hcalls=0` | the kernel doesn't search 255 CPUID leaves for Apple's own hypervisor | each question stops the VM, and ours isn't there | about 22 ms by the kernel thread's estimate |
| none | the VMM finds the places it changes with a table of the symbols and `memchr` | the search ran over the whole kernel for each place | 18 ms down to 7 on Linux, and the same memory byte for byte by its sum (the kernel thread's account). bdbc191 |

## Protections that are off by default

**The decision, 25 December 2026:** speed comes first for now, even where that turns off a protection of macOS, code signing checks included. Two conditions go with it: each change can be switched back for work that needs the
protection, and each is written down here. The project's owner decided this; before, signature checks stayed as they were (`vmm/guest/DECISIONS.md`).

All of this is inside the VM. Nothing changes on the Mac that runs it. "Saves" is what the entry measured, and "not measured" means just that.

| # | What is off or changed | Entry | Saves | What is no longer protected | Switch back by itself |
|---|---|---|---|---|---|
| S1 | System Integrity Protection: `csr-active-config` is 0xFEF, which turns off every part of it | 1 | nothing by itself; without it changed system files aren't expected to work | a program that runs as root can change system files, look into any process, set any NVRAM value and trace the kernel; kernel extensions without Apple's approval are allowed | `UVM_VMM_CSR=0` (1a01e55, not tried on a Mac yet). On the firmware path `OC_FLAGS="--csr 0"` for `vm-up.sh`, not tried |
| S2 | The system disk has no seal. Recovery comes without one, and HFS+ can't have one | 1, 30 | 0.37 s for HFS+ | macOS doesn't notice a changed system file when it reads it | none. An image from a registry is checked as a whole when it's fetched |
| S3 | The kernel isn't checked before it starts: the VMM loads it and changes it in memory | 12, and 14, 22, 23, 28, 29, 42, 46, 47 | 8 to 15 s for the direct boot | nobody checks Apple's signature on the kernel file at a start. Whoever can write that file on the Mac decides what runs in the VM | each change has its switch in its entry; the signature check has **no switch yet**. The firmware path doesn't check it either |
| S4 | The kernel always starts at the same address (`kslide` 0) | 12 | not measured | attacks on the kernel don't have to guess where it lies | **no switch yet** |
| S5 | The network driver accepts our entitlement beside Apple's | 14 | network 5 to 9 s sooner | any program signed ad hoc with that entitlement can name network cards | `NETKEY=` |
| S6 | The library cache has our signature, not Apple's | 11 | 0.3 s | that the system libraries are Apple's. Changes made later are still noticed, by our hashes | `RESIGN=0` for an APFS disk (`mkrecovery.sh`); none for the HFS+ disk |
| S7 | The library cache's data has no hashes, only its code | 43 | about 0.35 s from process 1 on, 0.5 s with the shorter list | a changed or damaged data page of the system libraries isn't noticed | `CACHE_HASHES=all` when the image is made |
| S8 | One check of the kernel is off until the agent first calls: that a single signature covers the library cache | 47 | 0.3 s | nothing once commands run: the check is on again before the first one. Until the full signature is there, 2 s after the start at most, pages that the small one doesn't cover aren't checked, and a program that maps the cache anew is refused | `CACHE_HASHES=code` when the image is made, and `UVM_VMM_CACHE_LATER=0` |
| S9 | A byte of the system libraries is changed, so that name lookups don't load libnetwork | 38 | 1.2 s to the first web answer | a VPN that is set to start for certain names doesn't, so that traffic would go out without it | `LIBNETWORK=1` when the image is made |
| S10 | Apple's services don't run, `amfid`, `trustd`, `securityd` and `tccd` among them | 4 | 3 to 5 s | nobody checks developers' certificates or asks for privacy permissions. With the driver of S13 on, the kernel refuses programs signed by a developer, but ran one without any signature and one whose content had been changed (`150.log` on 51576788335-live) | `uvm.launchd=1` or `kill -USR1 1`, with the services in the image (`KEEP`, `vmm/guest/README.md`) |
| S11 | Programs can lock more memory than Apple allows, for the first seconds | 29 | 0.5 s or more | one program can take memory from all others in that time | `UVM_VMM_PAGES_LATER=` and `UVM_VMM_PAGES_PRIORITY=` |
| S12 | The code that the kernel uses only at its start stays in memory, 320 KB | 46 | part of that entry's 0.5 s | a little more kernel code for an attack to use | `UVM_VMM_KEEP_KLD=` |
| S13 | macOS's code signing driver, AMFI, is off | 48 | nothing at the start; 6 s to the first answer of GitHub's Node | a program runs whoever signed it, also with entitlements it has no right to | `UVM_VMM_AMFI=1` |
| S14, **default after release 0.0.7** | The map of the library cache doesn't enforce signatures | 49 | 0.13 s, as commands needn't wait for the cache's full signature | library code that has no hash is taken for every program, also one marked to be ended for it. After the second part of the signature that is only a page that never got a hash. A page that differs from its hash still ends the program | `UVM_VMM_KILL_UNSIGNED=1`; commands then wait |

**Still on:** the kernel's own check of each page against its signature. A program signed to insist on its signature was killed after one word in it was changed, in each start of `206.log` (51684846461-live), and with S13 as well (`209.log` on
51700608396-live). Turning that check off too saved nothing, see below. Apple's drivers for the sandbox, quarantine, system policy
and Endpoint Security stay in the kernel (`vmm/kernel/sets/product.txt`). Each VM gets a new random seed at each start. The wall between the VM and the Mac is the same with and without all this.

**Not in the table, because they weaken nothing:** no zeroing of memory that is zero already (22, 46), no symbol table (42), the shorter driver list (23, 42) and the kernel kept for the next start (45), whose file is named by the settings it was made with, `UVM_VMM_SECURE` included.

### Who needs which

| Work | Needs back | Why |
|---|---|---|
| Building, unit tests, scripts, tools signed ad hoc | nothing | none of it asks for these protections |
| Signing an app, `codesign --verify`, `security` | S10 | they ask `trustd` and `securityd`. Checking a developer's program with `codesign -v` doesn't work in the VM yet, with either setting (`208.log` on 51700608396-live) |
| Running programs signed by a developer, such as GitHub's Node | nothing while S13 is off. With it back on, S10 as well: `amfid`, `trustd` and `dirhelper` are enough | without `amfid` the driver has them killed (`vmm/guest/README.md`) |
| Tests of signing, entitlements, provisioning or library validation | S1, S5, S10, S13 | with SIP off some checks are looser, so a test can pass here and fail on a user's Mac |
| Notarisation and Gatekeeper | S1, S10, S13 | sending an app to Apple needs only the network and signing. How Gatekeeper treats a downloaded app in this VM hasn't been tried |
| Security software and tests: SIP, kernel address, system extensions, privacy permissions | all | they test the very things that are off |
| VPN software | S9, S10 | see S9; system extensions haven't been tried |

A release should be checked once on a normal Mac, or in a VM with all of it on, whatever was used to build it.

### All at once

`UVM_VMM_SECURE=1` for `direct-boot.sh`, `uvm-start` or the VMM itself (`secure()` and `weakens()` in `kcboot.c`, 1a01e55, 25 Dec 01:44; S8 and S11 since 02:45). It's a first version: **no macOS has started with it yet**, and what it costs isn't measured.

| It switches back | It doesn't yet |
|---|---|
| S1: SIP on, all of it | S3: the check of Apple's signature on the kernel |
| S5: `NETKEY` is ignored. Nothing in the base can name the network card then, so the VM has **no network** | S4: the random kernel address |
| S8: the kernel checks the library cache's signature from the start (`UVM_VMM_CACHE_LATER` is ignored). A disk with the signature in two parts then probably doesn't start; the VMM says so | S2, S6, S7, S9 and S10 are part of the disk image. `SECURE=1` for `mkbase.sh` makes the HFS+ disk with `CACHE_HASHES=all LIBNETWORK=1` (S7, S8's one-part signature, S9) and marks it with `secure-base`; a secure start on a disk without that mark says which checks stay off and goes on. Apple's own signature needs an APFS disk with `RESIGN=0`, Apple's launchd `PID1=` |
| S11: no page records put off, so the limit for locked memory stays Apple's | |
| S12 | |
| S14, on `claude/guest-init-zojnqy`, where the change is | |
| boot arguments that turn checks off (`amfi…`, `-amfi…`, `cs_enforcement_disable`, `cs_debug`, `-no_compat_check`) are dropped, S13's among them | |

- With SIP on it isn't known whether our base starts at all, as its system files are changed and process 1 is ours.
- A VM folder that was made from an APFS image with `NETKEY` keeps its changed kernel file. Make the folder again for a secure start.
- A new change that weakens a check has to go through `weakens()`, so that this one setting keeps covering it, and gets a row in the table above.

### Tried, and left on

The kernel's own protections stay, because turning them off saved nothing. The kernel thread tried it after the decision (`claude/own-kernel-e8u16e`, 5087fb9 and 033333b, 25 Dec; its list with the share of each is
`vmm/kernel/PROTECTIONS.md` there). The switches exist on that branch for a Mac or a macOS version where it is different.

| What was turned off | Switch | Result |
|---|---|---|
| The read-only list of kexts for panic reports, the kernel's own tests of its cryptography, and DTrace's probes, which protect nothing | `UVM_VMM_PANIC_KEXTS=0`, `UVM_VMM_SELF_TESTS=0`, `UVM_VMM_DTRACE=0` | all three together 2.47 s against 2.54, middle of six rounds in turns, but one start took 4.28 s and the rest overlap: no difference (`531.log` on 51707019342-kernel) |
| The sandbox and six other policy drivers: AppleMatch, quarantine, system policy, KextAudit, Endpoint Security, the application firewall | `UVM_VMM_SANDBOX=0` | the kernel stops before it finds the system disk, in both starts that were tried (`532.log`, the same) |
| The check of each page against its signature | the boot argument `cs_enforcement_disable=1` | nothing gained: the guest thread counts a middle of 0.10 s more over six rounds in turns (its `DECISIONS.md`; `208*.log` and `209*.log` on 51700608396-live, `cs` against `now`) |

### Not off, but possible now

These were left alone because of the signature checks. After the decision they can be tried. None is a default, and none has a measured saving yet.

| Change | What it would turn off | Known so far |
|---|---|---|
| `amfi_allow_any_signature=1` | the kernel accepts any signature | less than S13 turns off. GitHub's Node, signed by its developer, runs with it without `amfid` (`150.log` on 51576788335-live). Its time isn't measured |
| No hashes for the library cache at all | that changed code in the system libraries is noticed | not tried |

## The benchmark

`vmm/bench/` times the finished set with each piece turned off in turn, and the pieces added one by one in the order they came: both the first command and the first answer from the web, as a saving in
one can cost time in the other. It hasn't run on a Mac; its workflow was tried out on Linux with stand-ins. See [`vmm/bench/README.md`](../vmm/bench/README.md)
for how it measures.

## Still unmeasured

No reason is missing any more. These have a reason but no comparison of their own on a Mac: the screen on the direct boot (5), vmnet beside the VM (15), the timers (17), lined-up memory (18) and fewer stops (25). The benchmark covers all of them.

## Figures that differ from the READMEs

| Where | Says | The log says |
|---|---|---|
| `vmm/recovery/README.md` | unpacked library cache: 1.3 s | 1.1 s over four boots (`122.log`) |
| `vmm/firmware/README.md` | BHYVE's shell after 32.6 s, 5 boots | 31.9 s; one of the five never got a shell (`171.log`) |
| `vmm/README.md` | virtio disks about 0.9 s faster | 0.8 s on average in one session, nothing clear in the other |
| `vmm/recovery/README.md` | process 1: first command about 5 s sooner than with a trimmed launchd | 5.0 s in one session, 2.7 to 3.2 in the next |
