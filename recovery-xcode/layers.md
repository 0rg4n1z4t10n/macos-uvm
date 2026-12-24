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
