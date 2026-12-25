# What each program needs on top of the Recovery base

One entry per program run in a booted Recovery VM (macOS 15.8.3, uvm-vmm). The
"files" column names paths on full macOS; the image is always made on the
machine that uses it, from its own macOS.

## Xcode 16.4 command line tools (clang, swiftc, xcodebuild)

| | |
|---|---|
| Runs | clang and swiftc build programs that run; swiftc compiles for iPhone and the Simulator; `xcodebuild -version`, `-showsdks`; `xcodebuild build` of `app/` for iPhone, unsigned, with storyboard and asset catalog |
| Files | the host's shared library cache instead of Recovery's: +1.45 GB packed for all 3,258 libraries, of which xcodebuild and its plug-ins need 333 that Recovery lacks (a smaller one: last section); paths in `added.txt`: 0.28 GB (framework resources, `MobileDevice`, the `/usr/bin` shims); Xcode with the iOS and macOS SDKs: 4.4 GB on its own disk |
| Settings | `/var/db/xcode_select_link`; the owner's own `com.apple.dt.Xcode.plist` with the accepted licence |
| Services | CoreSimulatorService for storyboards and asset catalogs, so the Simulator entry below applies to any app that has them |
| Recovery's services used | not separated yet |
| Boot time | not measured apart from the rest |
| Still fails | `Install Failed: Authorization is required to install the packages.` before each build; the build goes on. User lookups fail (Recovery's opendirectoryd serves no `libinfo`), without stopping a build |

## iOS 18.5 Simulator

| | |
|---|---|
| Runs | `simctl list`, `create`, `boot`; iOS reaches its home screen; screenshots |
| Files | the shared library cache and `added.txt` as above; `/Library/Developer/PrivateFrameworks` and the device types, 30 MB; the iOS runtime, 20.7 GB, and its shared cache, 3.7 GB, on local disks (over NFS iOS's launchd crashed) |
| Settings | a writable `/var/root/Library/Developer` (a link to a work disk) |
| Services added | none need installing: CoreSimulatorService, simdiskimaged and SimLaunchHost come with CoreSimulator and start on demand; AudioToolbox's XPC helpers, because coreaudiod crashed in a loop without `com.apple.audio.SandboxHelper` (fix not confirmed yet) |
| Recovery's services used | see `services-used.md`: authd, storagekitd, CodeSigningHelper, cvmsServ and its compiler agents, diskarbitrationd, launchservicesd, trustd, tccd are the first candidates to keep |
| Login session, GPU | neither is needed; iOS draws in software |
| Boot time | not measured apart from the rest |
| Still fails | wallpaper and two widgets missing on the first screenshot; sound untested |

## The same VM on another Mac

The tests here read Xcode, the libraries and the runtime from the Mac they run
on. A user who runs an image on a Mac without Xcode, or with another macOS,
needs those files in the image. Sizes are unpacked; packed ones aren't measured.

| Part | Where it goes | Size | From |
|---|---|---|---|
| Recovery with full macOS's library cache and `dyld`, `added.txt`, launchd's jobs | the base disk itself: the kernel and process 1 look for the cache on the root disk, so it can't be a layer added later | 5.0 GB of libraries in place of 0.9, plus 0.28 GB | the macOS that builds the image; must be the same build as the Recovery image |
| Xcode with the iOS and macOS SDKs, CoreSimulator, device types | read-only layer | 4.4 GB + 30 MB | the builder's Xcode |
| iOS 18.5 runtime | read-only layer; one for each iOS version | 20.7 GB | the builder's runtime |
| The runtime's library cache for this macOS build | beside the runtime; without it the Simulator makes it at first use, which hasn't been tried in the VM | 3.7 GB | made on the builder |
| An iPhone that has started once | the VM's writable disk, a fresh copy for each VM | 1 GB | made on the builder, 3 to 4 min |

- That is about 35 GB, most of it the runtime. A project that only builds for
  iPhone still needs a runtime, because `ibtool` and `actool` ask for one.
- The same maps make the image: `hostfs copy NAME/disk.map NAME.img` fills in
  the contents. Not tried at this size.
- Any Intel Mac with AVX2 can run it: full macOS has only the `x86_64h` cache.
- All of it is Apple's, so it goes to a registry of the user's own, never to
  ours. A build on each Mac from its own Xcode, as the tests do, needs no
  registry at all.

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
