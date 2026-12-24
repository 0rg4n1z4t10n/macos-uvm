# What each program needs on top of the Recovery base

One entry per program run in a booted Recovery VM (macOS 15.8.3, uvm-vmm). The
"files" column names paths on full macOS; the image is always made on the
machine that uses it, from its own macOS.

## Xcode 16.4 command line tools (clang, swiftc, xcodebuild)

| | |
|---|---|
| Runs | clang and swiftc build programs that run; swiftc compiles for iPhone and the Simulator; `xcodebuild -version`, `-showsdks`; `xcodebuild build` of `app/` for iPhone, unsigned, with storyboard and asset catalog |
| Files | the host's shared library cache instead of Recovery's: +1.45 GB (333 libraries that xcodebuild and its plug-ins load); paths in `added.txt`: 0.28 GB (framework resources, `MobileDevice`, the `/usr/bin` shims); Xcode with the iOS and macOS SDKs: 4.4 GB on its own disk |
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
