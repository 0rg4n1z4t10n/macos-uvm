# A microVM from the Mac's own system

Pedro's two modes, beside today's recovery image from Apple:

1. **Live:** the VM uses the host's kernel and reads the host's files as it runs. Nothing is downloaded or copied, and the VM's
   macOS is always the host's.
2. **Shared:** an image that others can pull. It holds a recipe and our own layers, and none of Apple's files: each Mac makes the base out of its
   own macOS (see "Mode 2 and registries").

**State, 2026-12-25, 05:30Z: both the host's own kernel and all of its files start a VM on Intel [M], as fast as recovery's.**

- **Kernel:** the host's `BootKernelExtensions.kc` is byte for byte the one in recovery of the same build (24H241, SHA-256 de0a0249…). First command after 2.76 s,
  2.94 with the copy from recovery (51673436211-hostbase, 010.log).
- **All of the host's system volume** (23.5 GB, 291,559 files, 157,931 folders) as the root, nothing copied. On one Mac, times from the VMM's start
  to the first command, in the order they ran (51722817714-hostbase, 014.log):

| Start | First command |
|---|---|
| Host's files, the cache's signature in one part | 3.29 s |
| Recovery | 1.82 s |
| Host's files, with a list of what process 1 reads ahead | 3.12 s |
| Host's files, that list and the signature in two parts (**the default now**) | 2.01 s, 1.91 s |
| Recovery | 2.03 s |

  On a second Mac, in turns with recovery (51729689984-hostbase, 016.log and 019.log): host's files 2.06, 1.93, 2.21, 2.44, 2.10 s, recovery 1.75, 1.97 s. The first runs,
  with neither, took 8.30 and 6.79 s against 2.94 and 3.75 (010.log), on a slower Mac and with older settings.
  On a third, slower one (51759929634-hostbase, 029.log), two starts each: host's files 3.05 and 3.20 s, with the signature in one part 3.82 and 4.18 s, `small` 2.89 and
  2.78 s, recovery (one part) 2.60 and 2.67 s. That is why the host's files keep two parts while images have one. `image.json` says which it is
  (`cache_hashes`), and `direct-boot.sh` and `uvm-start` have the VMM treat it so (`UVM_VMM_CACHE_LATER=1`).
- **Programs that the kernel ends in the first second or two.** With the signature in two parts, commands may come before the kernel has the whole of it: after
  0.2 to 0.3 s with recovery's cache, 0.5 to 1.6 s with the host's **[M]** (021.log, 022.log). A hardened program that uses a page without a hash in that time is killed;
  with recovery's base it was 19 of 33 programs started at once, in 3 of 3 starts **[M]** (51727728503-live, 230.log). The VMM turns signature enforcement off for the
  library cache's own map (`pages_before_their_hash` in `kcboot.c`), so a page without a hash is taken and a changed one still ends the program; with recovery's base no
  program was ended any more **[M]** (`vmm/guest/README.md`). `UVM_VMM_KILL_UNSIGNED=1` or `UVM_VMM_SECURE=1` gives macOS's own rule back, and commands then wait for the
  whole signature. With the host's files and 40 programs at once, 21 and 25 were killed in two starts with
  macOS's rule and 25 in a third, none in five with the change **[M]** (51759929634-hostbase, 029.log, 030.log). Rejected: a wider change of ours that let changed pages through too (024: no program ended in 5 starts,
  one in each of 4 with macOS's rule), always holding commands back, as the first one comes after 4.6 and 4.7 s, and the signature in one part, 3.2 to 3.6 s.
- **Why it was slower:** the host's library cache is six times recovery's and has seven files with other names (`dyld_shared_cache_x86_64h`), which process 1
  didn't know. It now hands over all their signatures beside the start (`vmm/guest/pid1.c`), and `vmm/guest/warm/24H241-host.txt` lists the 8.3 MB that the first
  command needs. Another build of macOS needs a list of its own (`vmm/ci/warmlist.sh BASE LIST`, one start); without one a start takes longer, nothing else.
- **The first start of a base** takes about 2.5 s more, once: our network program's name is written into a copy of the kernel.

Marks below: **[M]** measured on a Mac, with the log, **[L]** tested on Linux, **[S]** read in Apple's published source, **[E]** expected.

## What a Mac has on its disk

| File | Intel, macOS 15.8.3 | Use |
|---|---|---|
| Recovery's disk image, on the Recovery volume | 1.2 GB **[M]** (59 of our runs took it from there) | today's base, no download needed |
| The same on macOS 26.7.3 | 1.46 GB **[M]** (51532098847-hosts, 006.log) | the same; `get-basesystem.sh` once missed it there and downloaded |
| Kernel collection for starting up, `BootKernelExtensions.kc` | 66 MB, the same file in recovery and on the system volume **[M]** (51673436211-hostbase, 010.log) | the kernel |
| Library cache, `dyld_shared_cache_x86_64h*` | **4.98 GB** in 7 files **[M]** (51430721232-xcode, 001.log); recovery's is 0.89 GB **[M]** | every program needs it |

- The library cache decides an image's size. The host's holds the libraries of all of macOS, recovery's a fifth of that. All parts have
  to be there: the first one names the others and macOS maps them together **[E]**.
- All of these can be read by any user **[E]**, so neither mode needs administrator rights. The network card still does (vmnet).

## How the guest gets at the host's files

The hard part of the live mode is that the host's files have to be the guest's root, before the guest runs any program. Four ways:

| Way | Verdict |
|---|---|
| **A disk that is a list of host files** | **Chosen.** The VMM shows the guest a normal disk. Its folders and names are made once, and each block of a file's contents is read from the host's file when the guest asks for it |
| Hand the guest the host's own disk, read-only | No. The guest could read everything on it, the user's files too; the host changes it meanwhile; and it needs administrator rights |
| A shared folder (virtio-fs) as root | macOS can't start from one: only file systems that say so can be the root, and the kernel looks for a disk or a network card **[S]** |
| Start from the network (NFS) | The kernel still has the code **[S]**, but we would have to write a file server, and its driver isn't in the start-up set of kernel and drivers **[M]** (51430721232-xcode, 001.log) |

### The disk

`vmm/hostbase/hostfs.c` lists the chosen files and writes a small HFS+ volume around them, in one pass, without mounting anything.

- **Why HFS+ and not APFS:** it is simple enough to write ourselves, and macOS still starts from it. The kernel tries HFS+ as the root
  before APFS **[M]** ("hfs_mountroot" ahead of "apfs_vfsop_mountroot", as in 51348963643-uvm-vmm), HFS+'s source still allows it for
  macOS 26 **[S]**, and
  what Apple's recovery service sent us for macOS 15 is itself an HFS+ volume **[M]** (51532098847-hosts, 003.log).
- **Live:** `hostfs map` stores the folders, names and sizes, and for each file its path, size and time. The VMM reads that as a disk
  (`vmm/hv/src/lib/block_map.c`). A file that has changed since gives an error, never other contents **[L]**.
- **Image:** `hostfs copy` fills in the contents. Both modes give the same disk, byte for byte **[L]**.
- **Checked with** Apple's `fsck_hfs`, a reader of our own that looks every name up from the top as the kernel does, and memory
  checkers **[L]** (`test_hostfs.py`, `hv/tests/test_map.c`).
- **Isolation:** the guest sees only the files on the list. The list takes files of the sealed system volume that every user may read,
  and nothing from the Data volume. The guest can't write to the disk; its changes go to its own memory or to layers.
- **Memory:** VMs on one Mac share the host's copy of what they read, so a second VM finds it in memory already **[E]**.

The kernel finds the volume by its partition's ID, given in the device tree as `root-matching` **[S]** (`kcboot.c`, `media=UUID`).
That also skips the search for a volume group that APFS needs.

### The library cache's signature

Before the first program starts, the kernel reads the cache's signature, 32 bytes for each 4 KB. For the host's cache that is 39 MB,
against 7 MB for recovery's. `hostfs` gives the guest a signature with 20-byte hashes for the code only, in two parts, made from
the old one without reading the cache. That and the list to read ahead took the difference to recovery from 1.5 s to nothing **[M]** (see State).

### Listing the files

| All of macOS, 291,559 files, on GitHub's Mac with nothing in memory | Seconds **[M]** |
|---|---|
| One thread that asked for each folder's volume by its path (010) | 81 |
| One thread (014) | 26 |
| 8 threads | 29 |
| 32 threads (**the default**) | 15 |
| 32 threads, folders already in memory | 12 to 13 |
| Only the command line tools (`small`, 31,164 files) | 1.2 |

It happens once for each version of macOS. One mistake on the way: the Data volume has the same device number as the system volume, so a version that
compared only that listed the users' folders too and stopped with "too many files" (013). `hostfs` compares the file system's ID, and stays out of
`/System/Volumes`. A map holds no contents of macOS's files but the changed pages of the library cache; our own programs and lists, up to 8 MB each, are in it, so a
VM doesn't need them on the host any more, and an upgrade of uvm can't break a base that is in use.

## Commands

    vmm/hostbase/hostbase.sh live VMDIR                 # mode 1
    vmm/hostbase/hostbase.sh map [full|small]           # only its base; prints the folder
    vmm/hostbase/hostbase.sh recipe [full|small]        # mode 2: what another Mac needs, as JSON
    vmm/hostbase/hostbase.sh from RECIPE                # makes that base from this Mac's files, or says why it can't
    vmm/hostbase/hostbase.sh image DIR [small|full]     # a copy with the contents, for this Mac's owner only
    vmm/hostbase/hostbase.sh boot DIR VMDIR
    vmm/hostbase/hostbase.sh stop VMDIR

- `small`: command line tools, their libraries and what those read. `full`: all of the system volume, which has what recovery lacks (zsh, git's
  stub, the Simulator's services). None of it is started: process 1 is ours, as with the recovery base, and
  if it becomes Apple's launchd (`/usr/local/uvm/uvm-init launchd`), that finds only our three jobs. Apple's job files are in `/System/Library/LaunchDaemons.uvm-disabled` and
  `LaunchAgents.uvm-disabled`, and launchd's own list of jobs (`xpc/launchd.plist`) is a copy without them (`jobs()` in `base-spec.sh`, for all three
  kinds of base). A whole macOS has 852 there, a few of them under
  `AppExtensions` and `SystemLibraryTreeState`, which recovery doesn't have **[M]** (51739363921-hostbase, 026.log). An
  image that needs one of Apple's services names it (`services:`). With the host's files a VM starts with none of them: 3 job files of ours, 12 processes in
  all **[M]** (51759929634-hostbase, 029.log).
- **Switching to Apple's launchd** (`uvm-init launchd`, up to macOS 15 also `kill -USR1 1`) ended a VM on the host's files: a whole macOS makes launchd do all the steps of a Mac's start, and its
  disk check (`fsck -qL -R 1`) fails on a read-only HFS+ disk, which panics the kernel ("fsck[20] exited"). With recovery's files launchd says "BaseSystem environment
  starting" and leaves those steps out **[M]** (029.log, serial-over-live-stubs.log and serial-over-rec-1.log). What tells it so is `/System/Library/BaseSystem`, the only path of
  that kind in launchd's libraries that recovery has and a whole macOS lacks (032.log). So a base from a whole macOS has that name as a link that leads nowhere, and
  process 1 makes its target just before launchd takes over (`AS_RECOVERY` in `vmm/guest/init.c`). Until then programs see a whole macOS. launchd then ran and started Apple's jobs in six starts of six **[M]**
  (51759929634-hostbase, 033-lost4.log and 034.log). Rejected: a stand-in for `fsck`, as launchd then stops at its next step, mounting all disks (032.log).
- **Users have names.** Only root may read `master.passwd` on a Mac, so the list of files left it out, and a program that asked for a user got none: `trustd` ended with 78,
  as there was no `_trustd` (51794149465-hostbase, 038.log), and `codesign -v` had no answer. The base now has a `master.passwd` made from `passwd`, which everyone may read and
  which holds no passwords. After launchd has taken over, `codesign -v` accepts Apple's `ls` and refuses a changed copy, with all of the host's files and with `host:small`, one start each **[M]** (042.log).
- **Two Macs, one hash.** An Intel Mac and an Apple silicon Mac with 15.8.3, installed separately, agree on 171 of 179 folders; the 8 others are in `Preboot/Cryptexes/OS`, where Apple ships other files for each kind of processor **[M]** (037.log).
- **Nothing on the Mac changes.** Maps go to `~/Library/Caches/macos-uvm/host` (uvm: its own cache folder).
- Names outside ASCII are left out for now, and counted: 18 of 291,577. So are 85 files that not every user may read.

## What doesn't work yet

- **`services:`** in uvm's first release with `from: host`, which refuses them. `vmm/hostbase/uvm/services-from-host.patch` allows them (for the commit in `vmm/hostbase/uvm/onto`):
  `code-signing`, `runner` and `disk-images` each passed two starts of two, with the services there 6.3 to 10.5 s after `kill -USR1 1` **[M]** (51794149465-hostbase, 048.log). Only commands started after
  that reach them, so the waiting belongs outside the VM: ask with a new `uvm exec` until `launchctl print system/NAME` succeeds.
- **Sharing between different builds of macOS.** An image made on 24H241 only runs on Macs with 24H241, and only as long as they stay on it: after an update of macOS `uvm`
  says that the image has to be built again.

## Shared folders

`uvm run -v` works on the host's files as on recovery's base: both sides see each other's files, also while the VM runs, and `:ro` refuses writes **[M]** (51759929634-hostbase, 035.log).
Outside `/Volumes` the folder to mount on has to be made first, which makes the system disk writable (`uvm-init writable`). That is why every base has 6 GB of room in its volume (`room` in
`base-spec.sh`); it takes no space in the map, and what the VM writes goes to a file of its own. `/src`, `/opt/ro` and files in `/usr/local` worked with all of the host's files in one start,
which took 4.7 s for three folders **[M]** (036.log). With room the volume is 29 GB, above the 10 GB from which macOS sets a zone apart for often read files; there was none after that start.

`host:small` had only the link `mount_virtiofs`, not the file system it leads to, so `-v` failed there (039.log); with it two starts of two passed **[M]** (51794149465-hostbase, 043.log).
Since the volume has spare room for new folders in its catalog, making it writable takes 0.08 s instead of 4.7 **[M]** (039.log, one start with all files).

## Disks without hdiutil

A first `uvm build` ran `hdiutil` up to six times: `create` for the empty disk of all VMs, for the layer, for the layer of Apple's services and for the layer's second making, and `attach` and
`detach` around that last one, the first two at the same moment. It was suspected of silencing GitHub's Macs, which it doesn't explain: at 16:10:37 UTC on December 25 a Mac went silent within seconds
of a first build that no longer used `hdiutil` (51794149465-hostbase, 048). Four more logs end at that place (028-lost2, 034-lost5 and 034-lost6 on vmm-logs/51759929634-hostbase, 044-lost2),
and five sessions got through it (031, 035, 040, 044, 046). The cause is open. What stays is the time: with the base there, a build without steps takes 0.5 to 0.7 s **[M]** (046.log).

`hostfs` writes HFS+ already, so uvm asks it now (`vmm/hostbase/uvm/disks-without-hdiutil.patch`):

- **New disks:** `hostfs image`, with an empty journal as on macOS's own disks (from the KVM thread). An 8 GB disk takes a few MB and no time, as only what is in use is written.
- **Deleted files:** the layer was made anew from its files so that nothing a step deleted goes to a registry. `hostfs clean` writes zeros over free blocks, the ends of last blocks, unused parts of the three trees and
  the old journal, in place. It refuses a volume that wasn't unmounted cleanly, or that has a file which was deleted while open, and changes nothing then; uvm falls back to `hdiutil`.
- **Tests:** Linux writes to a volume of ours and to two of Apple's `newfs_hfs`, and deletes; afterwards no deleted name or content is in the disk, all files are as before and Apple's `fsck_hfs` agrees
  (`test_hfsclean.py`).

`uvm push` and `uvm base` still attach disks: to look for Apple's programs in a layer, and to unpack Apple's recovery.

## Mode 2 and registries

**An image with the host's files stays off every registry**, because it would put Apple's files there. `uvm push` refuses one. What is shared:

- **the recipe:** macOS version and build, which files, the SHA-256 of what the system volume holds (`system`: every name, mode, owner, size and link target, sorted) and of
  the kernel. `hostbase.sh from` refuses another build, other files or another kernel, so nobody gets a base that differs without knowing.
- **our own layers**, as with the recovery base.

`system` has to be the same on every Mac of a build, or no other Mac could use the image. So it leaves out file times, the order in which a folder's names
are read, and all that `base-spec.sh` adds or takes away (the line `system` in the spec comes before that), so two versions of uvm agree too. A longer list for
`small` does change its hash. The first version had the times in it. Two of GitHub's Macs agreed even so (014.log, 016.log), as
they start from one image of GitHub's and as the seal covers times as well; but a time says nothing about a file, so nothing is lost without it. `test_hostfs.py` makes
the same system twice with other times and another order, and changes six things one at a time **[L]**.

`system` doesn't read the contents, since hashing 23.5 GB takes more than 7 minutes **[M]** (014.log). macOS seals the system volume with a hash of everything, and
the build brings Apple's signatures of such hashes along, in the Preboot volume (`Firmware/*.root_hash.*.im4m`) **[M]** (034.log; which of them is for the system volume wasn't looked at). A Mac whose volume is still sealed
(`diskutil info /`, as GitHub's are) therefore has the build's own contents. On a Mac whose owner has broken the seal, a changed file of the same size goes unnoticed.

**The limit:** only a Mac with the same build can make the same base. An image that has to run on Macs with other versions uses `from: recovery`, which each Mac can
fetch from Apple. This replaces the first plan, an image with everything in it for any Intel Mac.

## In `uvm.yaml`

```yaml
from: host          # all of this Mac's macOS
from: host:small    # its command line tools
```

The uvm tool has this on its branch `claude/uvm-from-host-nnsngh`: the base has kind `host-files`, push sends the layers and
the recipe, pull makes the base from the puller's own files, and a start after an update of macOS stops with "build it again". Push compares the layers' files
with the host's: it lists the host's files, hashes only those as large as a layer's file, and refuses copies. All of it worked on a Mac with a registry on the Mac itself
**[M]** (51729689984-hostbase, 017.log and 020.log; 51759929634-hostbase, 028.log and 031.log): 3.1 MB went to the registry, and the pulled image ran a program and gave its exit code. A layer with a copy of one of Apple's programs was refused.

## Comparison

| | Recovery (default) | Live | A copy of the host's files, small |
|---|---|---|---|
| Download | none, the Mac keeps it on its Recovery volume; else 0.9 GB for 15 **[M]** (51532098847-hosts, 002.log) | none | none |
| Extra disk | 2.2 GB **[M]** | 0.34 GB: the map 0.21, two copies of the kernel 0.13 **[M]** | 7.4 GB **[M]** |
| Time to make, once | 53 to 80 s **[M]** | 13 to 15 s; small 1 to 3 s **[M]** | 177 and 443 s **[M]** (014.log, 013.log) |
| First command, same Mac | 1.82, 2.03 s | 2.01, 1.91 s | 3.68, 3.91 s, with the signature in one part and no list |
| macOS version | any that Apple offers | the host's; make it again after an update | the host's when it was made |
| Same on other Macs | wherever Apple's file is the same | with the same build | stays on this Mac |
| What's in it | few tools, a fifth of the libraries | all of macOS | tools and all libraries |

**Recommendation:** recovery for images that are shared or have to run on several versions of macOS. The host's own files where a job needs what recovery lacks, or
where the 2 GB matter. The copy has no use left: the map does the same in a tenth of the time and disk.

## Intel: still open

1. Live mode on macOS 14 and older, whose library cache lies elsewhere.
2. What runs in it that doesn't in recovery: git and Xcode's tools need a developer folder, which is on the Data volume.
3. A Mac whose macOS is updated while a VM runs: the VMM gives errors for files that changed **[L]**.

## Apple silicon

**The system volume alone isn't enough for the kernel; its files are fine for the disk.** From GitHub's Macs with macOS 15.8.3 **[M]**
(51599439548-facts-macos-15 and 51605243341-facts-macos-15):

- **The kernel for VMs is there:** `/System/Library/Kernels/kernel.release.vmapple`, 15 MB, readable by everyone, beside one kernel for
  each of Apple's chips. The system volume is the same on every Mac with that build, so every one should have it **[E]**.
- **Its drivers aren't.** All 862 drivers in `/System/Library/Extensions` and `DriverExtensions` lack their program; only their descriptions are left.
  That includes AppleVirtualPlatform, AppleARMPlatform, AppleVirtIO, apfs and corecrypto, which every VM needs. So nothing can be joined there,
  neither by Apple's `kmutil` (which also wants Apple's developer kit, `--allow-missing-kdk` or not) nor by a tool of ours.
- So the VM's kernel collection has to be downloaded once: from Apple's restore image, about 335 MB with the parts around it. The VM's files can still be
  the host's.
- That Mac also has a finished one for VMs, 21 MB, on its Preboot volume, because it is a VM. A real Mac has its own chip's there **[E]**.
- **The Intel kernel collection is there too**, the same 66 MB `BootKernelExtensions.kc` **[M]**. Of no use on that chip.
- The library cache is 4.9 GB for `arm64e` (and 4.9 GB more for Intel programs, which a VM without Rosetta doesn't need).
- Live mode needs our own monitor (`docs/apple-silicon-boot.md`), because Virtualization.framework starts only signed systems. The disk is the same one.

## HFS+ or APFS for the base

The same tool can write recovery's own files into an HFS+ disk (`base-spec.sh recovery`), with the library cache unpacked and signed again.
Compared with today's APFS disk: same files, same kernel, network card on, in turns, six starts each on one of GitHub's Macs, a fast one.
**[M]** (51597726132-hostbase, 007.log; medians in seconds)

| Stage | APFS | HFS+ | HFS+ faster in |
|---|---|---|---|
| Kernel up to its disk buffers (`nbuf_headers`) | 2.00 | 2.00 | no difference |
| Root disk found | 0.41 | 0.23 | 6 of 6 rounds |
| Root mounted | 0.10 | 0.03 | 6 of 6 |
| To the agent | 0.96 | 0.92 | 5 of 6 |
| First command answered | 0.35 | 0.34 | 4 of 6 |
| **In all, from the command that starts the VM** | **3.92** (3.78 to 3.97) | **3.55** (3.50 to 4.01) | 4 of 6 |

- **Apple's kernel takes our HFS+ disk as its root**, 16 of 16 starts on two Macs with macOS 15, and mounts it read-only. macOS 26 does too, see below.
- **The gain is the 0.25 s between disk and root.** No APFS container has to be opened, and APFS starts only when BSD has come up
  (`vmm/kernel/linux/DISK-WAIT.md`), while HFS+ has nothing to prepare. The kernel thread has a setting that lets APFS start earlier
  (`UVM_VMM_EARLY_CLASSES`); it may get part of the same gain and wasn't on here.
- **Settings:** those of `direct-boot.sh`, the static process 1 (`PID1=uvm`), the shorter driver list, `UVM_VMM_PAGE_CHUNK=1`,
  `UVM_VMM_PAGES_LATER=5000`, and the kernel thread's VMM up to 39f9855. The APFS starts had them all too.
- **The guest needed one fix.** With an HFS+ root the kernel calls the root "root_device". Our disk service didn't recognise it and mounted the
  disk a second time, with programs of its own that ran beside the first command and cost 0.2 to 0.3 s (51595025038-hostbase, 005's trace, 006.log).
  `vmm/guest/disks.c` now compares device numbers.
- These starts had `UVM_VMM_PAGES_LATER=5000`, which isn't a default any more because locking memory (`mlock`) fails with it. So the times aren't today's.

### macOS 26

macOS 26.7.3's kernel takes the HFS+ disk as its root as well, 4 of 4 starts on a Mac with that version, with the files and the kernel of its own recovery system
**[M]** (51604713045-hostbase, 008.log, which ran on another branch by accident). Three rounds in turns, medians: disk to mounted root 0.31 s against 0.75
on APFS, faster in 3 of 3; first command 6.53 s against 7.23, faster in 2 of 3. The totals aren't a fair race: the APFS disk had its library cache still
packed, `UVM_VMM_PAGES_LATER=5000` was on, and that Mac was slow and uneven.

**All of the host's own files** (live mode) start a VM there as well, 15 of 15 on the first Mac, with the host's kernel, which is byte for byte recovery's **[M]** (51899258129-hostbase, 050.log). First command after 4.42 s against 3.04
with recovery's files, middle of five in turns. Two things had to change:

- **The signature in two parts.** The VMM didn't find its place in 26's kernel, so the library cache kept one part, which costs more the bigger the cache is, and the host's is six times recovery's. It finds it now
  ([boot-decisions 47](boot-decisions.md#47-the-library-caches-signature-in-two-parts)). First command in seconds, middle of each Mac's pairs **[M]** (053.log and its lost runs):

  | Mac | Host, one part | Host, two parts | Recovery, two parts |
  |---|---|---|---|
  | 1 (2 pairs) | 6.75 | 5.77 | 4.13 |
  | 2 (4 pairs) | 7.47 | 4.92 | 4.09 |
  | 3 (4 pairs, very slow) | 8.47 | 9.71 | not reached |
  | 4 (4 pairs) | 6.19 | 4.83 | 4.56 |

- **The hand-over to Apple's launchd.** 26's kernel lets no program signal process 1, not even as root, so `kill -USR1 1` fails there. `/usr/local/uvm/uvm-init launchd` asks our init instead, which is process 1's child (054.log).

A read-ahead list made for that build didn't help (5.54 s, 050.log).

### The time to make the disk

| Version of the tool | Times on GitHub's Macs, seconds **[M]** |
|---|---|
| One thread copies, then `shasum` (before a60899c) | 20 to 155 in 12 disks, most 33 to 90 |
| Eight threads copy while four `shasum` run (a60899c) | 382 to 781 in 8 disks on macOS 15, 585 on macOS 26 |
| `repack.sh` and `mkrecovery.sh`, for APFS | 238 and 263 |

- **The threads made it about ten times slower.** They were added without a measurement on a Mac. Only about 30 s of the ten minutes were spent
  computing (kboot 077), the rest was waiting. For what isn't known yet: the reads through the mounted disk image, or the writes in any order into one file.
- **One thread is the fastest** **[M]** (51673436211-hostbase, 011.log, recovery's 2 GB): 32 s with one, 74 with two, 63 with four, 56 with eight. From Apple's
  packed image it takes 51 s, so unpacking it first is right.
- **The hashes cost nothing that shows** (51729689984-hostbase, 018.log, one thread, in turns): without them 98.8, 24.9, 18.4 and 15.1 s, with them, made on the way, 82.5 and
  25.0 s. The first of each is slow whatever it does. Four threads took 18 and 131 s, so one stays the default.
- It happens once for each macOS version on a Mac. Every image after that starts from a clone of the base, which takes no time.

### What HFS+ can't do

HFS+ would hold only the base: a system disk that nobody writes to. Layers, the Data volume and anything a build writes to can stay APFS or
in memory. From HFS+'s source, `hfs_vfsops.c` and `hfs_vnops.c`, which list what a volume supports **[S]**:

| APFS has | HFS+ | Does the base need it? |
|---|---|---|
| Clones: a copy of a file that takes no space (`cp -c`) | no | No, it is read-only. Layers and data do, for a quick `cp -R` of a cache: keep those on APFS |
| Snapshots | no | No. A VM's changes go to memory or a layer, never into the base; copies of the whole disk are made on the host, whose APFS clones the image file |
| A sealed system volume, checked by a hash of everything | no | Recovery's disk loses its seal in today's base too, once we change a file, and the guest's kernel accepts that. An image is checked as a whole by its registry digest |
| "The root is a snapshot", from which dyld knows that no library was replaced | no | Today's base doesn't have it either; our process 1 tells dyld (`vmm/guest/README.md`) |
| Firmlinks, which join the system and Data volumes under one path | no | Not for recovery, which Apple itself hands out on HFS+ **[M]**. For the host's files we use symbolic links, so `realpath /Users` says `/System/Volumes/Data/Users` |
| Volumes that share one partition's free space | no | No: one volume, made to size |
| Compressed files | **yes**, the same kind | We don't use it: `hostfs` stores files unpacked, which starts faster and makes the raw disk larger. The packed image in a registry hardly changes |
| Sparse files | no | No. A build that writes them needs APFS |
| File times to the nanosecond | whole seconds | Not for a system disk. For sources and build products yes: tools compare times |
| Names kept as written | stored in Unicode's decomposed form | `hostfs` leaves names outside ASCII out for now, and counts them |

`hostfs` itself keeps neither extended attributes nor hard links yet (a second name becomes a copy).

**The risk is the future.** Apple treats HFS+ as the old format. macOS 26's source can still start from it; a later macOS may not, and then that
version's base has to be APFS again. The image format needs no change for that, since a layer is just a disk.

## The Mac sessions

Scripts are in `vmm/hostbase/live`; a push to `vmm/hostbase/ci/session-on` starts a session with the number in `vmm/ci/hostbase-start`. The Mac desk gives it its turn (`vmm/ci/mac_desk.py`).

| Script | Settles | State |
|---|---|---|
| 004 to 007 | HFS+ against APFS with recovery's files, macOS 15. 007 is the one to run again | done |
| 008 | The same with macOS 26 | done |
| 010 | The host's own kernel with recovery's files, live mode against recovery's base | done |
| 011 | What the time to make the disk goes into. No VM | done |
| 013, 014 | Listing with threads, the signature in two parts, the list to read ahead, a copy of the small set | done |
| 016, 019 | The same base and the same times on a second Mac | done |
| 017, 020 | uvm with `from: host`: build, push to a registry on the Mac itself, pull, run | done but for the refusal of copies |
| 018 | The base disk with and without hashes | done |
| 021, 022 | Programs that end early while the signature is incomplete | done |
| 024 | The VMM's change for that | done |
| 025 to 028 | All of uvm again: build, refusal of copies, push (3.1 MB), pull, run. Passed in 028, after three differences between a whole macOS and recovery were found | done |
| 029, 030 | None of Apple's jobs in the host's bases, 40 programs at once, why launchd ends the VM | done |
| 031 | uvm as handed over: the same as 028, and it compiles for Apple silicon | done |
| 032 to 034 | What makes launchd start as it does with recovery's files, and that it does | done |
| 035 | `services:` and `-v` with `from: host` in uvm | `-v` passed; the services were asked before launchd ran, 040 asks again |
| 036, 039 | A shared folder outside `/Volumes`, a writable `/usr/local` | passed with all files in both; 0.08 s in 039. `host:small` lacked `mount_virtiofs` |
| 037 | `system` folder by folder, to compare with another Mac (`ci/system.sh`) | done: 171 of 179 agree |
| 038, 042 | Why `trustd` ends on the host's files, and that it stays with users' names | done, `codesign -v` works |
| 040 | `services:` with `from: host` in uvm, once launchd runs | launchd started them; the test's shell couldn't see it, 046 asks again |
| 043 | `-v` with `host:small` | 2 of 2 passed |
| 044 | `uvm build` without hdiutil: five first builds, Apple's `fsck_hfs` on the disks | 5 of 5 built, no hdiutil seen, `fsck_hfs` agrees also after writes |
| 045 | What launchd runs at the takeover on recovery's files and not on the host's | done: recovery has `rc.temporaryDataVolume`, a whole macOS none, so some folders were missing |
| 047 | The same with a program of ours under that name | the folders are there, 2 of 2 |
| 048 | `services:`, waited for from outside, with a beacon every second | first Mac lost at the first build; the second: 6 of 6 passed (`codesign -v`, GitHub's runner's services, `hdiutil`) |
| 046 | `services:` through `uvm exec` | asked too early again: the command itself waited, on the side from before the takeover; 048 waits outside |
| 050 | macOS 26: the host's files against recovery's, with and without a read-ahead list of its own | 15 of 15 starts; 4.42 s, 5.54 with the list, 3.04 with recovery's files |
| 051 | macOS 26: 40 programs at once; the hand-over to launchd | 3 starts, no program killed; the hand-over isn't possible by signal: "Operation not permitted" |
| 052 | macOS 26: uvm's `services:` | build and run work, the hand-over fails as in 051 |
| 053 | macOS 26: the signature in two parts against one | four Macs: on three the two parts are faster (9 of 10 pairs), on a very slow one slower; no program killed in 8 starts; level with recovery to 0.8 s behind |
| 054 | macOS 26: the hand-over by `uvm-init launchd` | 3 of 3: the host's files, `small` and recovery's; `codesign -v` right in each. `amfid` crashed once on `small` and was started again |
| 055 | macOS 26: uvm 0.0.11's `services:` with that | 3 of 3: `code-signing`, `runner`, `disk-images`, there after 9.3 to 10.9 s. `-v` at any path isn't in uvm 0.0.11 yet |
| 001 | What an Intel Mac has. No VM | waiting |

## What helped

Everything under `vmm/hostbase` is our own code. For `docs/credits.md`:

| What | Where | Licence | How |
|---|---|---|---|
| HFS Plus Volume Format, Technical Note TN1150 (Apple) | developer.apple.com/library/archive/technotes/tn/tn1150.html | Apple's documentation | read: `hostfs.c` and `hfsclean.c` write and read the format from it |
| Apple's `newfs_hfs` and `fsck_hfs`, as Debian's hfsprogs | packages.debian.org/hfsprogs | APSL 2.0 | used: the tests let them make and check volumes |
| Linux's hfsplus file system | kernel.org, fs/hfsplus | GPL-2.0 | used: the tests write to our volumes with it; its code wasn't read for this |
| XNU, Apple's published kernel source | github.com/apple-oss-distributions/xnu | APSL 2.0 | read: the journal's header (KVM thread) and the short kind of hash that the library cache's smaller signature uses |
| SHA-256, FIPS 180-4 | csrc.nist.gov/pubs/fips/180-4/upd1/final | public domain (US government) | read: `hostfs.c` has its own on Linux |
| GUID partition table, UEFI specification | uefi.org/specifications | UEFI Forum | read: the table around the volume |
