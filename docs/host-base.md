# A microVM from the Mac's own system

Pedro's two modes, beside today's recovery image from Apple:

1. **Live:** the VM uses the host's kernel and reads the host's files as it runs. Nothing is downloaded or copied, and the VM's
   macOS is always the host's.
2. **Image:** an image made from the host's files, with its own kernel. It runs on another Mac with the same kind of processor,
   whatever macOS that Mac has.

**State, 2026-12-24, 22:00Z:** VMs have started from a **map** of a Mac's files, with no disk made and nothing copied: recovery's files, and
recovery's with the host's own library cache, both with recovery's kernel. The map took 9 s to make for recovery alone and 3 s with the host's cache;
the first command came after 6.4 s and, with the host's cache and Apple's launchd jobs, 9.6 s, or 6.2 s once the Mac had read the cache **[M]**
(51629418427-xcode, 501.log, 502.log, 505.log; settings of 17:00Z, so slower than today's). **Not tried yet:** the host's own kernel, and the whole
of the host's system volume as the root. Script 010 tries both and compares the two modes. Recovery's files as an HFS+ disk are the default base
(`vmm/ci/mkbase.sh`); the Mac keeps them on its Recovery volume, so that needs no download either.

Marks below: **[M]** measured on a Mac, with the log, **[L]** tested on Linux, **[S]** read in Apple's published source, **[E]** expected.

## What a Mac has on its disk

| File | Intel, macOS 15.8.3 | Use |
|---|---|---|
| Recovery's disk image, on the Recovery volume | 1.2 GB **[M]** (59 of our runs took it from there) | today's base, no download needed |
| The same on macOS 26.7.3 | 1.46 GB **[M]** (51532098847-hosts, 006.log) | the same; `get-basesystem.sh` once missed it there and downloaded |
| Kernel collection for starting up, `BootKernelExtensions.kc` | 66 MB in recovery **[M]** (51445212982-uvm-vmm); the host's own: script 010 | the kernel |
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
against 7 MB for recovery's, where cutting it to 4.3 MB saved 0.25 s. `hostfs` gives the guest a signature with 20-byte hashes, made from
the old one without reading the cache: 25 MB. It is the same as what `recovery/resign.py` makes **[L]**. The larger cache will still
cost start-up time, perhaps 1 to 2 s **[E]**. That is the first thing to measure.

## Commands

    vmm/hostbase/hostbase.sh live VMDIR                 # mode 1
    vmm/hostbase/hostbase.sh image DIR [small|full]     # mode 2: disk.img, boot.kc, image.json, sources.sha256
    vmm/hostbase/hostbase.sh boot DIR VMDIR             # start from such an image
    vmm/hostbase/hostbase.sh stop VMDIR

- `base-spec.sh small`: command line tools, their libraries and what those read. For images.
- `base-spec.sh full`: all of the system volume. Costs nothing in live mode but the list, and gives the VM what recovery lacks (zsh, git's
  stub, the Simulator's services). None of it is started: process 1 is ours, as with the recovery base.
- **Nothing on the Mac changes.** Maps go to `~/Library/Caches/macos-uvm/host`, one for each version of macOS.
- Names outside ASCII are left out for now, and counted. They need Unicode's decomposed form.

## Mode 2 and registries

- **The image refers to nothing on the Mac it came from.** It has its own kernel collection, so kernel and files always match, and a Mac
  with an older or newer macOS can run it. What limits it is the processor: Intel images need an Intel Mac.
- **Reproducible:** the same build of macOS and the same list give the same bytes **[L]**, up to our own guest programs. `image.json` records
  the version, the build, the kernel's hash and the hash of `sources.sha256`, which lists every file taken. `BUILD=24H241` refuses any
  other Mac, instead of making something else.
- **Push and pull** need no new kind of registry. The disk goes up in the chunks of `docs/spec/oci-image.md`, which skip empty
  space. One layer has to be added: the kernel collection, `application/vnd.uvm.kernelcollection.v1`, beside the disk.
- **The image holds Apple's files.** We push none to our repository, its releases or GHCR. Users choose their registry; Apple's licence
  doesn't allow passing macOS on, so a private one is the sane default, and `uvm push` should say so once for such an image.
- **Option, not built:** a layer could hold only the list with each file's hash. Pulling it would need a Mac with exactly that build, so it
  can't replace mode 2. It would suit a team whose Macs are all on one version.

## Choosing the source in `uvm.yaml` (proposal for the uvm tool)

```yaml
from: host                  # an image from this Mac's files (mode 2)
from: { host: { files: small, build: 24H241 } }   # refuses another build
from: recovery              # this Mac's recovery image; downloaded from Apple only if it isn't there
from: { recovery: { version: "15.8" } }           # always from Apple
```

Mode 1 is a way to run, not something to build or push: `uvm run --host`, with `provision` steps as layers on top. Such a layer notes the
host's build it was made on, and `uvm` refuses it after an update of macOS.

## Comparison

Rows with **[E]** wait for a Mac. Recovery's figures are the other threads' and mostly from one or two boots.

| | Recovery image from Apple | Recovery image on this Mac | Live | Image, small | Image, full |
|---|---|---|---|---|---|
| Download | 0.9 GB for 15 **[M]** (51532098847-hosts, 002.log) | none | none | none | none |
| Extra disk | 3 GB, 0.75 GB packed **[M]** | the same | tens of MB **[E]** | about 5.5 GB, 1.5 to 2 packed **[E]** | about 15 GB **[E]** |
| Time to make | download + 80 to 90 s **[M]** | 80 to 90 s, once **[M]** | seconds, once for each macOS version **[E]** | under a minute **[E]** | minutes **[E]** |
| First command | 6.0 and 6.4 s on a fast Mac **[M]** (51582079753-kboot, 061.log), 8.9 to 10.5 s on a slow one **[M]** (51585467719-kboot, 063.log, 5 boots) | the same | to be measured | to be measured | to be measured |
| macOS version | any Apple offers | the host's | the host's, always | the host's when it was made | the same |
| Runs on another Mac | yes | yes | no | yes | yes |
| What's in it | few tools, a fifth of the libraries | the same | all of macOS | tools and all libraries | all of macOS |

**Recommendation so far:** live mode for a user's own Mac. For images, start from the recovery image that the Mac already has: it is
a sixth of the size of the host's own files and downloads nothing either. The host's files are worth it for an image that needs
libraries recovery doesn't have.

## Intel: still open

1. Does the host's own kernel collection start a VM? It is made to start any Mac of its processor type, and the KDK for 15.8.3 and recovery
   on that Mac are the same build, so probably **[E]**. Which drivers for VMs it holds shows in the first test. Apple's virtio driver is
   in the start-up set of recovery's.
2. (Answered: macOS 26 starts from our HFS+ disk too.)
3. What the 5 GB library cache costs at start.
4. Must kernel and files match? Mode 1 and 2 always take both from one system. The host's kernel with recovery's files is only a test.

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

### The time to make the disk

| Version of the tool | Times on GitHub's Macs, seconds **[M]** |
|---|---|
| One thread copies, then `shasum` (before a60899c) | 20 to 155 in 12 disks, most 33 to 90 |
| Eight threads copy while four `shasum` run (a60899c) | 382 to 781 in 8 disks on macOS 15, 585 on macOS 26 |
| `repack.sh` and `mkrecovery.sh`, for APFS | 238 and 263 |

- **The threads made it about ten times slower.** They were added without a measurement on a Mac. Only about 30 s of the ten minutes were spent
  computing (kboot 077), the rest was waiting. For what isn't known yet: the reads through the mounted disk image, or the writes in any order into one file.
- Now one thread copies again, and hashes each file on the way, so 48,000 files are opened once and not twice **[L]**. Script 011 times that on a Mac, with 1 to 8
  threads and with Apple's packed image mounted directly, and records what the slow case waits for.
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

Scripts are in `vmm/hostbase/live`; a push to `vmm/hostbase/ci/session-on` starts a session with the number in `vmm/ci/hostbase-start`. It waits on Linux
until no other job waits for an Intel Mac (`ci/turn.sh`).

| Script | Settles | State |
|---|---|---|
| 004 to 007 | HFS+ against APFS with recovery's files, macOS 15. 007 is the one to run again | done |
| 008 | The same with macOS 26 | done |
| 010 | The host's own kernel with recovery's files, live mode, an image of the host's files, against recovery's base. At most 9 starts | next |
| 011 | What the time to make the disk goes into. No VM | next |
| 001 | What an Intel Mac has. No VM | waiting |
| 003 | An image made from the host's files, and started | waiting |
