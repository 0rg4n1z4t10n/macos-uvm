# Xcode as three layers for uvm

| Layer (`layers/`) | Base | Disks above it | Writable disk | launchd | What it's for |
|---|---|---|---|---|---|
| `compile` | plain Recovery | `uvmxcode`: Xcode with the iOS and macOS SDKs, 11.6 GB | uvm's own, empty | never | `withsdk swiftc`, `withsdk clang` |
| `build` | Recovery with full macOS's library cache, launchd's jobs and `added.txt`: 4.1 GB + 0.76 GB more | the same, `uvmbuild` (CoreSimulator, device types, receipts, our scripts; 30 MB) and the iOS runtime, 20.7 GB | uvm's own, empty | before the first build | `xcodebuild` for iPhone and the Simulator |
| `simulator` | the same as `build` | the same, and `uvmsim`: iOS's library cache, 3.7 GB | `uvmwork` with an iPhone that has started once, 0.5 to 1 GB | before the first build | unit tests, UI tests |

Sizes are what each part holds; on the Mac that builds them, only the iPhone is copied. The build layer has the iOS
runtime because `ibtool` and `actool` refuse to work without one.

Results so far come from the same files on two disks (`tools/mkmap.sh`), not yet from the three layers:
build for iPhone 348 s (an earlier build), app and tests for the Simulator 111 s, all 4 unit tests 87 s after an
iPhone start of 437 s (script 623). The UI test doesn't pass yet. Compiling has only been seen with full macOS's cache in the VM, and
with plain Recovery in a chroot: `trylayers.sh` settles that.

## Why the second addition is another base, not a layer

The library cache decides it, and the rest follows the cache:

- **The cache.** The kernel maps one library cache for all programs with the same root folder, when the first program
  with libraries starts. In the VM that is `uvm-init`, which only then mounts the layers. A later cache would reach nobody.
  The kernel also takes a cache only from the root folder's own volume (XNU, `vm_unix.c`; from memory, not looked up).
- **Union mounts.** `layers.c` and `disks.c` mount a layer at `/Volumes/NAME` and merge nothing. macOS's own union
  mounts merge one folder, not what's below it, and would come too late for the cache too.
- **dyld's environment.** `DYLD_SHARED_CACHE_DIR` gives each process a private copy of a 5 GB cache, and protected programs,
  launchd's jobs among them, ignore it. No use for CoreSimulator.
- **A second root.** `chroot` into a layer with a whole system does get a cache of its own. In our chroot test the Simulator service
  was missing and Swift macros broke. Process 1 would have to move everything over, to reach what a base gives at once.
- **launchd's jobs.** launchd reads its list from the root disk. A layer can add jobs (`services`), but can't take away the
  Recovery app, WindowServer and the others that start by themselves.
- **`added.txt`.** Links into a layer could work, but these files must be from the same build of macOS as the cache, so they stay with it.

As a map this base costs no disk. The VM started in 4.8 to 8.2 s with it, against 2.9 to 5.9 s for plain Recovery (three starts each), so
`compile` keeps plain Recovery.

## Setup in the VM

`/Library` and `/private/var` are in memory and new at each start, so something has to run in each VM:

- `compile`: nothing. `uvm-layer.json` puts Xcode's tools and `withsdk` on PATH; `withsdk` names the SDK, which the shims in
  macOS's `/usr/bin` do elsewhere.
- `build`, `simulator`: `/Volumes/uvmbuild/guest/ready.sh`, again while it answers 75. It
  1. mounts the APFS disks (`mounts.sh`),
  2. asks for launchd (`kill -USR1 1`) and ends with 75: only programs started by the agent that launchd starts find its services,
  3. links and copies what Xcode looks for (`setup.sh`): CoreSimulator, runtimes, receipts, the licence, the
     `roleaccountd` folder with mode 700, developer mode.

  18 s in script 623, once per VM. As a launchd job of the layer (`services`) it would race with the first command.

## What a new VM gets

- Read-only and shared by all VMs: Xcode, CoreSimulator, the runtime, iOS's cache.
- `/Volumes/uvmwork`, which `/uvm` leads to: a clone, so it costs no time or disk until it is written to. With `simulator` it holds the iPhone as it
  was after its first start, so tests always begin the same way. DerivedData goes there too and ends with the VM.
- An iPhone in a read-only layer would have to be copied in each VM, 0.5 to 1 GB.

## How they are made

Each `uvm.yaml` has one `offline` step, `layers/host.sh`. It runs on the Mac, writes lists of the Mac's own files for `vmm/hostbase`'s `hostfs`
and names the disks in `$UVM_OUT/plan`. The iPhone is made in a set of its own, not among the user's Simulators.

- **On the user's Mac:** lists (`hostfs map`). They stop being valid when Xcode or macOS is updated; then build again.
- **For a private registry:** `hostfs copy` fills the contents in (`COPY="uvmxcode uvmbuild uvmsim ios base" tools/mklayer.sh simulator`), about 45 GB.
  That is Apple's software, so it's the user's own responsibility, in a registry only they can read. The base must be copied too, unless the other Mac has the same build
  of macOS. The Mac needs AVX2, as full macOS has only the `x86_64h` cache.
- **In our public registry and repository:** these recipes, nothing else.

## What uvm would have to change

uvm parses the recipes today, but `RecoveryBuilder` refuses `offline` steps. `tools/mklayer.sh` does that part until then.

1. **`RecoveryBuilder`: `offline` steps**, run before any VM starts, with `UVM_OUT`, `UVM_ROOT` (Recovery's system mounted read-only) and `UVM_VMM`. Then
   follow `plan` (`layers/host.sh` describes it): `map` through `hostfs map`, `device`, `work`, `base` by passing `EXTRA` to
   `base-spec.sh`. Without other steps, make no `uvmdata` disk and start no VM. Cache key: `tools/diskid.py`.
2. **`DiskSpec`: a `source`** of `file` (as now), `map` or `device` with a path. `DirectBootSession` needs no other change: it already leaves out its own
   empty disk when an image brings a writable one. The final step must not make that one read-only.
3. **Base kind `host-image`** for a base with `EXTRA`; `PushPolicy` already refuses it. Push must also refuse `map` and `device`
   disks. For private use: `uvm push --with-host-files`, only to registries that the user has listed in uvm's settings.
4. **Devices need root:** `/dev/rdiskN` of the runtime isn't readable for a VMM run as the user. `RUNTIME=map` avoids it.

## What the VMM's tree would have to change

1. **`guest/layers.c`, `agent.c`, `agent_exec.c`:** two more names in `uvm-layer.json`, `"launchd": true` and `"setup": "guest/setup.sh"`. Before
   the first command, after `layers_wait`: with `launchd`, signal process 1 and hold commands for the agent that takes over; then run each `setup` once, in the
   layers' order, and refuse commands with its output if it fails. Also `"env"`, to set `DEVELOPER_DIR` and `SDKROOT` without `withsdk`.
   A VM that only compiles never pays for launchd.
2. **`guest/disks.c`, `mount_disk`:** a volume whose raw device can't be opened is given up, which is every APFS volume. Mount it once with
   `mount_apfs -o rdonly` to learn its name, then on `/Volumes/NAME`, with `-o rdonly` if the disk is read-only. `mounts.sh` can go then.
3. **`ci/mkbase.sh`:** nothing for a copied base, it passes `EXTRA` on. A mapped one needs `hostbase.sh`'s `make_base map` for `recovery`.

## Try it

- Linux: `VMM=/path/to/vmm recovery-xcode/tools/checklayers.sh`. Checks the recipes and makes all disks from stand-ins.
- Intel Mac: `VMM=/path/to/vmm OUT=/path/to/work recovery-xcode/tools/trylayers.sh [compile] [build] [simulator]`.
  `RUNTIME=map` tries the runtime as an HFS+ disk made of its files; iOS has never started from one.

## Open

- User lookups fail: Recovery's opendirectoryd serves no `libinfo`. No build stopped for it.
- `Install Failed: There is not enough space available on "uvm"` before each `xcodebuild`; it goes on.
- 9 GB of memory is what was tested; less wasn't tried.
- The recipes are for Xcode 16.4 and iOS 18.5 (`IOS_ID`, `IOS_BUILD`).
- Which of Recovery's services Xcode uses: `services-used.md`.

## A smaller library cache

Full macOS's cache holds 3,258 libraries in 4.98 GB. `tools/slimcache.py` keeps
the files' sizes and every offset, and turns the pages of libraries that nobody
loads into holes. A layer doesn't store them and a sparse file has no blocks for them.

| | Libraries | Unpacked | |
|---|---|---|---|
| Full macOS's cache | 3,258 | 4.98 GB | measured, run 51430721232 |
| Recovery's own cache | 681 | 0.9 GB | measured |
| Xcode adds what it must have | 333 | - | counted from the binaries; names in `xcode-libs.txt` |
| Xcode adds through weak links | 204 | - | counted; dyld loads these too when the cache has them |
| Smaller cache: all three | about 1,215 | 1.7 to 2.3 GB | **estimated**: Recovery's 0.9 GB, 537 more at the average 1.5 MB, up to 0.6 GB of shared tables. Packed like the full one (1.8 GB) that is 0.6 to 0.85 GB |

It hasn't run on Apple's files yet, only on the made-up cache of
`tools/test_slimcache.py`. That run's logs name the 333 (015.log) and, for the
smaller programs, the weakly linked ones (003.log); of Recovery's 681 there is only the count. On a
Mac the last two come from the caches themselves.

**What stays.** For each library to keep and all it links to: its segments, symbol
table, export list and the pages of the string pool its symbols use. Everything
that belongs to no single library stays too: headers, mappings, slide info,
Objective-C and Swift tables, dyld's prepared starts. A page is a hole only if
nothing but cut libraries (or zeros) is in it. Then every pointer in kept
libraries' data is followed, and cut pages they lead to come back (shared strings).

**A program that wants a cut library** gets dyld's own answer, `Library not
loaded: ... (no such file, not in dyld cache)`, or an error from `dlopen`, as with
Recovery's cache today: the names are taken out of the index in which dyld looks
them up. Apple's prepared starts of programs go by number, past that index, so
one stays only if the program was found and links to nothing cut; the others
start the general way. This follows how dyld is known to work and is to be
confirmed in the VM. If a jump into a hole happens all the same, the page's hash is still that of
Apple's code, so with the checks on the program is killed for an invalid page.
With them off it runs zeros until it crashes. The list `cut-libraries.txt` is in
the VM beside the cache, and `slimcache.py whose` finds its names and address
ranges in dyld messages and crash reports.

**Which libraries.** `tools/usedlibs.sh mac OUT` builds for iPhone and the
Simulator and runs the unit tests with `DYLD_PRINT_LIBRARIES`, which Xcode's
services get through launchd; programs that dyld prints nothing for are looked at
with `vmmap` as they run. `coverage.tsv` names those seen by neither. A recording also has the
libraries opened by name, which the binaries' links don't show; `named.tsv` lists
cut libraries that a kept one names in its strings, the first suspects when
something fails. `usedlibs.sh static OUT` gives the size without running anything.

**Why not just record the ranges the VM reads?** That would be smaller still,
but it holds for one run: another storyboard or an error path reads a page that wasn't
recorded, and gets zeros inside a library that did load, with no message. It's
good for the order in which a layer's blocks are fetched, or if a missing block can
still be fetched. Whole libraries fail by name.

**Into a disk.** `CACHE_DIR=OUT/slim/dyld tools/mkmap.sh NAME cache jobs files`
works with `hostfs` as it is; the VM then reads the holes as zeros from the sparse
copy. For an image (`hostfs image` or `copy`) to have the holes too, `hostfs`
needs `hostfs-holes.patch`: it skips holes of a cache that has
`cut-libraries.txt` beside it. Tested on Linux with `test_slimcache.py HOSTFS` and `test_hostfs.py`.
