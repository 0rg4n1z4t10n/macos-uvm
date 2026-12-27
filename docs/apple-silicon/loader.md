# What we change to start Apple's kernel and recovery on Apple silicon

For whoever tries another macOS version. All of it works on macOS 27.3.1 (26C91), the only version that it has run with. The reasons in full
are in [decisions.md](decisions.md), the measurements in [measured.md](measured.md).

Each change has one of these marks:

- **needed**: the VM doesn't start without it, or stops on the way, as the text says.
- **speed**: it starts without it, only later.
- **windows**: a program without a window runs without it, but no app does.
- **ours**: it brings our own programs in.

"Seen" means that we ran a start without it and saw what fails. "From the source" means that Apple's public source or the kernel's own
text says so.

## Two ways to start

The owner wants a start that is trimmed as far as it goes, and one that leaves recovery nearly as it is, where each change is justified. Only
the first exists today. For the second, the last column says what stays: **stays**, **goes**, or **open**.

## The kernel, in memory only

Apple's file stays as it is. `place_kernel` in `src/loader.c` finds the places, `src/image.m` and `src/vmm.c` change them. The places
are kept in `kernel-places.raw`, beside the kernel that is laid out for mapping (`kernel-placed.raw`), and both are made again when the kernel or
our program changes. The kernel gets a new random address at each start.

| Change | How the place is found | What fails without it | Mark | Taken back with | In the compatible start |
|---|---|---|---|---|---|
| 19 calls for pointer-authentication keys: the instruction after each (`cbnz x0`, a wait without end) becomes nothing, or the call `hvc #0` becomes `hvc #1`, which our monitor answers | Two instructions in a row: `hvc #0`, then `cbnz x0` to itself (`0xd4000002`, `0xb5000000`). At most 64 | The public hypervisor framework refuses `hvc #0`, and the kernel waits forever at its first call. Seen | needed | `KEYS=shared` picks the first form. One of the two has to be there | stays, as `hvc #1` |
| Calls for keys that nobody answers become "the answer is 0": numbers 4 and 5, and 3 with `KEYS=shared` or up to macOS 14.0 | `hvc #0` after instructions that put `0xc1000003` to `0xc1000005` into `x0`, looked for up to 8 instructions back | Nothing. 0.65 s of each start of Terminal and 0.03 s up to the first command | speed | `KEY_CALLS=all` | goes |
| The check for a root disk sealed by Apple: one branch becomes nothing | The text "rootvp not authenticated after mounting", the code that takes its address, then the branch to that code | "rootvp not authenticated" and a panic, for any root that isn't a RAM disk. Seen | needed for a disk, not for a RAM disk | `ROOT=memory` | goes: recovery's image as a RAM disk needs no change |
| The key store's storage: the driver's `load` waits 50 ms and says "nothing stored", `save` says "done" | By name: `AppleVirtualPlatformXART::load` and `::save` in AppleVirtualPlatform, `IOSleep` in the kernel | The driver waits for a disk part that only a real Mac has. `containermanagerd` waits for the driver, and each app in a sandbox for that. Seen. A command without a window doesn't notice | windows | `STORAGE_WAIT=on` | stays, until our monitor offers such a storage |
| Image4's wait after each setting it writes: 10 ms becomes 0 | By name: `storageWrite` in Image4, then the first call with a constant argument from 1 to 1000 | Up to 100 ms at each start | speed | `NONCE_WAIT=on` | goes |
| The kernel's check of each signed page returns "checked, nothing wrong" at once (`cs_validate_hash`) | The text "offset not aligned to cshash boundary", the function whose panic it is, or the one that calls it where the compiler has put the panic apart. It has to keep its fifth and sixth argument, where the two answers go | Nothing. 30 ms of each start of Terminal | speed | `PAGE_CHECKS=on` | goes |
| The list of drivers' descriptions is replaced by a shorter one, off for now ([driver-list.md](driver-list.md)) | The section `__info` of `__PRELINK_INFO` | Expected: 22 to 29 ms, not measured yet | speed | `DRIVER_LIST=apple` | goes |
| macOS 12 to 15, with a RAM disk: the kernel's setting `kern.osreleasetype` already says "Restore" (`is_restore_system`) | The setting's description, "The ReleaseType from SystemVersion.plist"; the pointer to it stands 40 bytes after the pointer to the setting | Sandbox refuses everything that isn't on APFS, `/dev` too, with "Input/output error", and Apple's loader in process 1 loses 1.65 s with it. Seen in 13.0 to 15.6.1 | needed | `+launchd-tells` | goes with a base on a disk, which has a start disk to protect. Stays with a base in memory: recovery's own `SystemVersion.plist` has no such word, so nobody else would say it |
| macOS 12 to 13.3.1, on a processor without `FEAT_SSBS`: bit 44 is taken out of a value that the kernel compares with SCTLR_EL1 (`without_ssbs`) | `cmp` and `b.ne` to itself, where the one side was read from SCTLR_EL1 just before and the other is built with `movk #0x1000, lsl #32`. Five places | Each program without pointer authentication, the shell for one, stops the kernel in an endless loop. Seen on an M5 in 12.0.1, 12.6.1 and 13.0 | needed | none: without it no shell | stays |
| After "CPU halted" a call to our monitor | The text "CPU halted", the code that takes its address, the instruction after the next call | The monitor never hears that macOS has shut down, and powers the VM off 10 s after it was asked to | needed for a clean end, not for the start | no setting yet | open: a power chip that the kernel knows would do the same |

**The calls for keys in all versions.** `rig/key-calls.c` puts each kernel for a VM that Apple still serves in memory with our loader, on Linux and without running it, and compares the calls that the loader finds with
a second search of its own. In all 146 of them, from macOS 12.0.1 to 27.3.1, there are ten: 3 and 4 four times each, 5 twice. The loader finds all, changes nothing else, and with `KEY_CALLS=all` leaves them alone (run 52047398949).

**The check of signed pages in all versions.** The same job finds `cs_validate_hash` in all 146 kernels. It's called from two places up to macOS 15.3.2, and from five since 15.4 (run 52055705164). Only 27.3.1's was run with the change.

**The two changes for older versions in all kernels.** The same job finds the setting in all 119 kernels before macOS 26, and the five comparisons in all 34 from 12.0.1 to 13.3.1. From 13.4 on there are none (run 52062563716).
Started were twelve of the 146.

**Why the kernel has to be told that it's a restore system.** Sandbox protects the start disk, and looks for it before it allows anything on a file system other than APFS. With a RAM disk there is none: "Sandbox unable to determine
protected devices." In a restore system it doesn't ask, and it knows one by `kern.osreleasetype`. launchd writes that setting from the disk's `SystemVersion.plist`. Our small system has no launchd, and with one the word comes after
Apple's loader has looked for `/dev/null` thirty times. macOS 26 and 27 don't ask this way any more.
With Apple's own launchd as process 1 (14.6.1) the word doesn't disturb: it prints "kern.osreleasetype is already set, skipping" and goes on.

`not_recovery` finds a sixth place, what the kernel keeps about the kind of system (by name: `os_variant_has_internal_diagnostics`). Nothing uses it in a
normal start.

If one isn't found, `load` prints a line that starts with "note" and goes on. Only the calls for keys have no such line: with 0 places the start
stops at the first call.

## What stands for Apple's boot loader

| What the kernel gets | What fails without it | Mark |
|---|---|---|
| Boot arguments of revision 3, version 2, as a table of fields at fixed places | It can't read them. The form changed between versions of XNU, so this is the first thing to compare for another version | needed |
| Apple's own device tree for `vma2macosap`, its open values filled with zeros or left out | There's no other description of the machine | needed |
| `random-seed`, 256 bytes | Panic. Seen | needed |
| An empty settings store in the V3 format, 64 KB, two banks | Panic. Seen | needed |
| `manifest-properties` with `ECID` and `BNCH` | Panic in the signature checker. Seen with both missing, not with one | needed |
| 15 security values set to 1 and 10 set to 0, `chip-id`, `board-id`, `boot-command`, hashes | Drivers read them. Not tried one by one | open |
| `lp-sip0` as 0xfff | Nothing known. It turns system protection off (`SIP=on` takes it back) | goes in the compatible start |
| `osenvironment` as `upgrade`, `boot-type` as `remote` | Together with `-restore`, launchd's short way through its own start | speed |
| `has-xart` and `ean-storage-present` left out | As with the key store's storage above | windows |
| `avp-ctrr` left out | It promises a device that we don't have | needed, not tried alone |
| `gfx` and `iosurface-mapper` left out, except with windows | They promise the graphics card | needed without a card |
| `avp-rtc`, `pvpanic`, `pl061-buttons` left out, `pl031-rtc` kept | Fewer drivers | speed, not measured alone |
| The trust cache just below the kernel, the tree, arguments and RAM disk above it | "Trust cache too high" and a stop. Seen | needed |
| An AES engine, a clock, a serial port, the framework's own interrupt controller | The key store waits forever without the first, the kernel up to 30 s without the second | needed |

Arguments: `-noprogress` (without it an endless loop in the progress bar, seen: needed, as long as there's no screen), `-restore` (speed), `-nobsdmgroot` (skips
the switch to a second system image, not tried without it), `rd=md0` or `root-matching` (where the root is: needed).

## Recovery's files

Our base is recovery's own disk (`BaseSystem`), written anew as one HFS+ volume by `hostfs`. `src/base.m` decides what changes.

| Change | What fails without it | Mark | In the compatible start |
|---|---|---|---|
| Written anew as HFS+ in place of APFS | Nothing known. APFS has containers and snapshots that take time to mount. The time isn't measured on Apple silicon | speed | goes |
| `/sbin/launchd` is our `uvm-init`, Apple's is `/sbin/launchd.apple` | Our process answers commands 0.14 s after the start, before launchd would have started a job. It becomes launchd when windows are wanted | speed, ours | goes: launchd is process 1, and our agent is one more job in its list |
| `/usr/local/uvm` with our programs, and their hashes in the trust cache | The kernel runs no program that Apple hasn't signed. Nobody could give the VM a command | ours | stays |
| About 200 of 240 jobs out of launchd's list | The window server wasn't up within minutes under emulation. Never tried with all of them on a real Mac | speed | goes |
| Jobs added: our agent and network, `appleeventsd`, `mDNSResponder` and its helper, `tell-network.sh` | Without `appleeventsd` an app can't be asked for a window or to quit (error -600, seen). Without the name service, WebKit finds no server (seen) | windows | the last three are open: recovery runs its own on a real Mac, and with all jobs they may not be needed |
| `rc.cdrom.sh` and `rc.temporaryDataVolume.sh` replaced | Apple's scripts mount empty RAM disks over folders that our process already uses | needed only with our process 1 | goes |
| The window server's job writes to a file | Its messages are lost, since `logd` doesn't run | for looking at faults | goes |
| `NSRunningInBaseSystem` off, `NSAutomaticWindowAnimationsEnabled` off | Windows can't be minimized, and fade over black | windows | stays, as settings of the user, not as files |
| The light look's drawings come from the Mac, or the dark ones stand in | Web Browser crashes over a white page. Seen | windows | stays |
| Left out: `DriverKit`, `Isp`, `DriverExtensions`, `/usr/standalone`, firmware, drivers for real graphics and Wi-Fi, the installer app, `/System/Installation` | Nothing seen. `/System/Installation` is how programs tell that they run in recovery: some then turn functions off | speed and size | goes, except for `/System/Installation`, which is open |

## What is tied to macOS 27.3.1

- The address of Apple's restore image, in `src/fetch.m`. `versions.txt` has the oldest and newest image of each version.
- The name of the installer app that is left out, in `src/base.m`.
- Two choices about the graphics card, made for macOS 27's driver (`enableProcessIsolation` and its newest level).
- Recovery's disk is encrypted in this version, and a program for that has to read Apple's key first. Before macOS 15 it isn't (see below).
- Not tied on purpose, but known from this version alone: the 0xc1000001 call, the V3 settings store, the arguments' revision, the number of 19 calls.

## What Apple's images hold

Read from the tables of contents of the images in `arm64-boot-test/versions.txt`, by `rig/versions.py` on 26 December 2026.

| macOS | Kernel for a VM | Recovery's disk | A start with recovery downloads |
|---|---|---|---|
| 11.0.1, 11.6 | **none**. These images hold kernels for real Macs only | | |
| 12.0.1, 12.6.1 | yes | packed, not encrypted | 719 and 691 MB |
| 13.0, 13.6 | yes | packed, not encrypted | 631 and 670 MB |
| 14.0, 14.6.1 | yes | packed, not encrypted | 747 and 787 MB |
| 15.0, 15.6.1 | yes | encrypted | 792 and 910 MB |
| 26.0, 26.6.2 | yes | encrypted | 1,062 and 1,163 MB |
| 27.0, 27.3.1 | yes | encrypted | 1,332 MB each |

All twelve have the same names for the parts in Apple's list, `Ap,BaseSystemTrustCache` included. Apple's own framework runs macOS 12 and later as a VM, too. For macOS 11 our
monitor would have to look like a real Mac with an M1 to its kernel: another interrupt controller, clock, power and storage. That is
another project, so macOS 11 stays with Intel.

## A base from another version

1. `uvm-boot-test fetch ADDRESS` takes another image from Apple's download server. It reads the parts for `vma2macosap` alone: kernel, device tree, trust
   cache and RAM disk. An image without that entry has no kernel for a VM.
2. `uvm-boot-test place FOLDER 4` lays the kernel out without starting it. `FOLDER/layout.txt` has one `site` line for each call for keys, and the output says
   where each other place was found. Look at this before the first start: no `site` line, or a place at 0, says which row above needs work.
3. A start with the RAM disk alone (`+own`) answers whether the kernel comes up. It needs neither the base nor windows.
4. `uvm-start --make-base DIR` makes the base. Today it takes the image in `src/fetch.m`. For another version it needs that address as a setting, which
   comes with the test over all versions.
5. Windows last: names of launchd's jobs and private functions of the window server change most between versions.
