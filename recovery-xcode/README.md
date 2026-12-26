# Xcode in macOS Recovery

Question (Pedro, 2026-12-23): can macOS Recovery, booted as a small VM, compile
and test an iOS project with Xcode, what has to be added to it, and what needs
full macOS instead?

Status: the "In a booted Recovery VM" section holds the results that count. The
inventory and the chroot check were made on a full macOS host.

Setup: GitHub's `macos-15-intel` runner, Xcode 16.4, iOS 18.5 Simulator. The
runner and its Recovery image are the same macOS build, 15.8.3 (24H241). Xcode,
the runtimes and Recovery come from the runner each time; none of Apple's files
are stored in this repository, in artifacts or in a registry.

## In a booted Recovery VM

uvm-vmm, 4 CPUs, 6 GB, Recovery 15.8.3 with the host's shared cache and
`added.txt`, controlled over the serial shell. The Recovery app, WindowServer
and loginwindow are switched off.

| Tried | Result | What it took |
|---|---|---|
| CoreSimulatorService without a login session | starts as root, and starts simdiskimaged and SimulatorTrampoline | additions 1, 2 and 4 below; launchd makes the `user/0` domain by itself |
| `simctl list devicetypes` | works | same |
| `simctl list runtimes`, `list devices` | `Failed to create simulator device set` until `/var/root/Library/Developer` could be written; then works, 0.3 s | a work disk, and a link to it in the Data template |
| `simctl boot`, iOS runtime over NFS | `Failed to start launchd_sim: could not bind to session, launchd_sim may have crashed or quit responding`, after 89 s; the kernel log shows launchd_sim crashed while loading its shared cache | - |
| `simctl boot`, runtime and cache on the VM's disks | works: `Booted` after 81 to 94 s | runtime copied with `dd` (20.7 GB), cache on the work disk (3.7 GB), `tools/runtime.sh` |
| iOS finishes starting, no GPU | yes: `bootstatus` ends, home screen on a screenshot. Between 11 and 18 min after `simctl boot`, with a device whose first start had been done on the host | nothing more |
| The same with a new device | not finished after 25 min ("Data Migration", registering built-in apps); it was still moving | - |

Without a Metal device iOS draws in software. The boot logo, icons and text are
right; the wallpaper and two widgets were missing on the first screenshot.

### What Recovery can take, and what needs full macOS

The list, with what each addition costs: [`what-works.md`](what-works.md). Building, signing, unit and UI tests of an iOS app all work; nothing that
was tried needed an installed macOS. What iOS's programs want from the system, for other work: [`ios-programs.md`](ios-programs.md).

### On the base without firmware

The base (`vmm/README.md`, `vmm/recovery/README.md`) starts Apple's kernel
directly, with a process 1 of ours and none of Apple's services. Xcode is a
layer on it:

- **No copies.** `tools/mkmap.sh` lists files of the Mac, and the VMM shows the
  list to the VM as a read-only disk (`vmm/hostbase`): Recovery with full macOS's
  library cache, and a disk with Xcode, CoreSimulator and iOS's library cache.
  Only the iPhone's data, 540 MB, is copied. The lists take 78 to 109 s on a
  fresh Mac, where preparing by copies took 25 min.
- **The iOS runtime's disk is used in place**, by its raw device (`/dev/rdiskN`):
  the VMM asks a device for its size only when it is a raw one, and showed the
  other kind as an empty disk. It and the work disk are APFS, which uvm-init
  doesn't mount as a layer, so `guest/mounts.sh` does.
- **launchd on demand, and its jobs too.** The VM starts without launchd, and
  `kill -USR1 1` brings it up when the Simulator is wanted, in 3 to 8 s.
  `tools/demand.py` takes away what makes Recovery's jobs start by themselves, so
  each runs only when a program asks for its service. After the tests
  `guest/census.sh` lists the jobs that ran.
- **The logging service.** iOS's `diagnosticd` used most of a CPU. The VM's own
  `diagnosticd` was started through a socket named `reflect-listener`, and its
  load rose and fell with iOS's, so iOS probably sends it a copy of its whole log
  (inferred). `live/704.sh` compares starts with it and without.

Results, GitHub's `macos-15-intel`, VM with 4 processors, logs on branch
`vmm-logs/51673501263-xcode`, two Macs (the second from 623 on):

| Script | Step | Result in the VM |
|---|---|---|
| 613 | from the VM's start to a shell with all disks and launchd | 41 s |
| 613 | app and its tests built for the Simulator | succeeded, 168 s |
| 614 | iPhone starts (its first start was on the Mac, 134 s) | 788 s to a finished start |
| 614, 615 | unit tests, UI test | failed: Xcode's `dtarbiter` didn't start, because `xpcroleaccountd` wants its folder with mode 700 |
| 623 | the app and its tests built again, on another Mac | 111 s |
| 623 | iPhone starts, without the crash reporter | 437 s |
| 623 | unit tests, with that folder repaired | all 4 pass, 87 s |
| 623 | UI test | failed after 226 s: `Timed out while loading Accessibility`; a message to iOS's `backboardd` timed out |
| 624 | the same iPhone started again in the same VM | 904 and 961 s, of which 750 s wait for the VM's audio service and 140 s are iOS |
| 628, 631 | why the audio service (`coreaudiod`) aborts | Recovery lacks `/System/Library/Components/AudioDSP.component`, now in `added.txt`; without the service iOS's launchd retries for ever |
| 632 | app built for iPhone | 57 s |
| 632 | signing, ad hoc: a macOS program, the Simulator app with Xcode, the iPhone app | sign and verify; a changed program is refused |
| 632 | signing with a certificate made in the VM | refused, its trust can't be stored (error 13) |

Next session, run 51729042549, logs on `vmm-logs/51729042549-xcode`, a Mac about half as fast, lost after
2 h 47 min. The scripts were renumbered during the session; the numbers are those of the logs:

| Script | Step | Result in the VM |
|---|---|---|
| 708 | the three layers of `layers.md` | compile and build pass; the Simulator's iPhone hung, see the next row |
| 708 to 713 | iPhone start without 71 of iOS's services (`tools/ios-off.txt`) | not up after 20 min: iOS's `backboardd` never answers, and from 425 to 650 s hardly anything runs. On the Mac the same list costs nothing (38 s for a start) |
| 715 | the audio service with the components it lacked | runs and waits for work, no more crashes |
| 718 to 722 | iPhone start with all of iOS's services | past that point in under 102 s; the whole start took more than 700 s |
| 722 | where that goes | up to 240 s everything needs the processors; from 260 to 500 s they're half idle while `lsd` and `CoreSimulatorBridge` register iOS's built-in apps one after the other |
| 718 | app and tests built, unit tests | 256 s; all 4 pass, 225 s |
| 718 | UI test | failed as before, `Timed out while loading Accessibility` |
| 719, 720 | what fills the system log | `vfs_xattr: doubleagentd port not valid` (1,717 of 5,108 lines), and 421 I/O errors on Xcode's disk: the VMM doesn't tell the guest that a disk is read-only, so it mounts it for writing. `readonly-disks.patch` |
| 723 | the same start again in a new VM | 817 s. `lsd` says itself what it does: `__LAUNCH_SERVICES_IS_REBUILDING_THE_DATABASE_BECAUSE_IT_DID_NOT_EXIST__`, until 9 min into the start |
| 724 | what `backboardd` waits for meanwhile | an answer from `lsd` |
| 727 | why that database didn't exist | the Mac's iPhone has it as `com.apple.LaunchServices-6291460-v2.csstore`; a Simulator that root runs looks for `System-com.apple.LaunchServices-...` |
| 728 | a start from 723's disk, which has that one | the database is used as it is, but still 825 s; now 60 to 105 programs are ready to run for most of the time while the four processors are 50 to 90 % busy |
| 728 | what `backboardd` waits for then | itself, see below |
| 728 | `readonly-disks.patch` | no more I/O errors, 421 before |
| 730 | reading the iOS runtime's disk on this Mac beside the running VM | 9 to 25 ms for each 64 KB, 2 to 7 MB/s, through `/dev/rdiskN` and `/dev/diskN` alike |
| 746 | a profile of the VM while iOS starts (`UVM_VMM_PROF`, `vmm/tools/kprof.py`) | each small read from the iOS disk stopped a virtual processor for 21 ms, 1,391 times in the first minute: `UVM_VMM_READ_NOW` reads on it, even from the Mac's slow disk. `reads-side-by-side.patch` |
| 752 | the same with that patch, first 6 minutes | the disk is 2 % of the time; see "Where the time goes" |
| 756 | after `purge` on the Mac | the Simulator gives up: `launchd failed to respond`, 60 s; `simboot.sh` tries three times now |
| 759 | the first iPhone of a normal user, 245 services off, 3 processors, 5 GB | home screen complete with widgets, after 12 to 17 min |
| 769 | what `diagnosticd` and `appprotectiond` do all the time then | clients call three of the services that are off (`com.apple.dmd`, `com.apple.geod`, `com.apple.navigationService`) 270 times a second, 68,000 log lines in 40 s. They're on again |
| 771 | with those three, 4 processors, 6 GB | the calls are gone. From 640 to 750 s the VM is three quarters idle while `lsd` registers apps and extensions one by one, because iOS has another path than on the Mac, where this iPhone started first; its widgets are drawn again after that |
| 771 | app and tests built beside the starting iPhone | 532 s, against 144 to 256 s without one. So build first |
| 778 | iOS mounted at the Mac's path in the VM | not possible: `/Library` is a link to `/System/Volumes/Data/Library` there, so programs see that path. `guest/firststart.sh` starts the iPhone once in the VM instead |
| 780 to 787 | the first start in a VM with the app built before, on a Mac that had become slow | iOS up and idle after 1,260 s, but `simctl bootstatus` never ended: `CoreSimulatorBridge` waited for `nanoregistryd`, which was off. With it switched on by `simctl spawn booted launchctl bootstrap` and the bridge restarted, app installs worked at once |
| 788 | unit tests as the normal user, 240 services off | all 4 pass, 457 s beside iOS redrawing its widgets |
| 788 | UI test | the message to `backboardd` gets its answer now; then `Timed out waiting for AX loaded notification` |
| 792 | the VM's start in turns, three rounds, 4 GB | first command after 2.7 to 4.1 s (Recovery alone), 3.4 to 5.4 s (with the full library cache), 3.5 to 5.3 s (everything, four disks) |
| 793 | app and tests built, on a new and calmer Mac | 101 s |
| 793 | signing by name with a certificate made in the VM, in a keychain of its own | a macOS program and the iPhone app sign and verify, though the certificate isn't trusted; the refusal in 632 was of the trust setting, not of the signature |
| 793 | the iPhone's first start in the VM, as the normal user, `UVM_VMM_LAZY_TIMER=1` | 353 s |
| 793 | unit tests, 60 s later | all 4 pass, 225 s |
| 793 | **UI test** | **passes**, 338 s: 215 s for the test, of which 172 s are the app's launch |
| 794 | the same iPhone's second start, in another VM | 297 s |
| 794 | UI test right after it, then the unit tests | the test's runner was killed 60 s after its start; the unit tests pass, 316 s. `guest/settle.sh` now waits until the VM is calm |
| 795 | 793's profile | exits cost a quarter of 752's (a calmer Mac), and the timer 1,300 settings a second at 24 us; copying and zeroing pages now come first, 40 % |
| 796 | a layer that stands in for `/System/Library` and brings the full cache | mounted, but programs kept Recovery's cache: our guest programs were older than the change that lets process 1 ask the kernel for the new one |
| 797 | the `build` layer with iOS's library cache | first command 7.8 s, app for iPhone 170 s |
| 798 | the smaller library cache with the kernel's messages on | refused: `owned by uid=501 instead of 0` |

Session of 26 December, run 51899910662, logs on `vmm-logs/51899910662-xcode`, on release 0.0.10's VMM with `library-layer.patch` and its own
`vmm/kboot/131.patch`:

| Script | Step | Result in the VM |
|---|---|---|
| 801 | the VM's start in turns, three rounds, 4 GB | first command after 3.3 to 6.3 s (Recovery alone), 5.9 to 10.3 s (everything) |
| 802 | archive, Metal shader, debugger, Swift package with tests | all pass: 244, 12, 14, 112 s |
| 802 | Apple's other tools | `notarytool`, `stapler`, `xcresulttool` start. `xctrace` lacks Instruments' libraries and `devicectl` zsh, both on the disks since; `altool` misses a file of its own, `Defaults.properties` |
| 803 | everything, with 1 GB of free room on the system disk in place of 6 | no difference: 4.5 to 7.8 s against 4.6 to 8.7 s |
| 804 | full macOS's library cache as a layer over Recovery's `/System/Library` | programs get it once launchd runs: first command 5.6 s, app for iPhone 166 s |
| 807 | the smaller library cache, its files root's | the VM starts and compiles Swift; `ibtool` and `actool` end at once, without a word |
| 808 | the `simulator` layer from its recipe: made, its iPhone started once in a VM | 382 s, then 450 s for that start |
| 808 | a new VM from it: build, start, wait until calm, tests | build 137 s; iPhone up after 227 s, calm 94 s later; **unit tests pass, 141 s; UI test passes, 144 s** |
| 809 | the same without `chronod`, which draws the widgets | up after 269 s, calm 20 s later; the UI test passes. The sum is the same within what Macs differ, so it stays on |
| 810 | with a network, our own `net` and `dns` going on under launchd | the VM has its address; no name is found, probably because Apple's `mDNSResponder` takes the lookups. `git` and `devicectl` start |
| 811 | the smaller cache once more | no answer from the VM, twice, on another Mac |

**The Simulator must not run as root.** iOS's `backboardd` answers questions about accessibility settings. If a program isn't
the normal user, it asks `backboardd` "as mobile", and in a Simulator of root's `backboardd` isn't either, so its
main thread sends the question to itself and waits for the answer until it times out, again and again
(`_axPreferenceAsMobile`, `_copyValuePreferenceApp`, `accessibilityPreferenceAsMobile`, `_AXIPCSendData`, log `backboardd728.txt`). XCTest's
first message for a UI test goes to that thread: `Timed out while loading Accessibility`. The app database's other
name has the same cause. `guest/user.sh` runs commands as a user `runner`, made by the control channel's `uvm-adduser`.

### Where the time goes

Not in iOS and not in Recovery, but in leaving the VM. GitHub's Intel Mac is a VM itself, so each time our VM needs its
monitor (an exit) two hypervisors take turns. Profile 752, minutes 2 to 4 of an iPhone's start, 4 processors:

| What | Share of the processors' time |
|---|---|
| setting the APIC's timer, 730 times a second at three exits each, mostly at the end of a thread's 10 ms | 37 % |
| copying pages that iOS's programs write to (copy on write), into memory the VM uses for the first time | 21 % |
| zeroing new pages | 10 % |
| programs themselves | 10 % |
| checking the signatures of pages (SHA-256) | 5 % |
| interrupts between processors | 3 % |
| disk | 2 % |

An exit costs 0.1 to 0.2 ms when the Mac is calm and up to 1 ms when all processors want one. So 90 to 97 % of the time
`ps` shows for iOS's programs is "system" time. On a real Mac an exit takes some microseconds, and none of this should show; nobody has
measured that yet. What helps on GitHub's Macs:

- **Fewer programs:** `tools/iosoff.sh` leaves out 240 of iOS's 360 services. A service whose clients never give up, or wait for it, must stay (`ios-keep.txt`); `log show` in the Simulator with `failed lookup` finds the first kind, `guest/stacks.sh` the second.
- **Memory that was used before is fast,** so the build should come before the iPhone. 4 processors are faster than 3.
- **7 GB at most:** with 9 GB the runner's 14 GB run out, and its Mac falls silent.
- **An iPhone that has started in a VM before,** see 771.
- GitHub's own programs (an updater of its virtualization software that calls `diskutil` in a loop) take most of one of the Mac's 4 processors on the Mac of this session.

`guest/bench.sh` measures the first use of memory: 68 s for 400 MB, against 0.9 s on the Mac.

Problems on the way that weren't Xcode's:

- launchd ignores its job cache (`/System/Library/xpc/launchd.plist`) once
  anything under `/System` changes, and reads the plist files instead. Jobs left
  out must go from both (`tools/launchjobs.py`), or the Recovery app comes back.
- diskarbitrationd mounts the work disk by itself, and `diskutil` hangs; the
  setup script takes volume names from `ioreg`.
- `pkill` needs `sysmond`, which Recovery lacks (now in `added.txt`).
- Large NFS reads stalled for good after some minutes, twice.
- User lookups fail: Recovery's opendirectoryd job registers only the `.api`
  name, not `.libinfo` and `.membership`. xcodebuild made about 1,100 failed
  lookups per run. Swapping in full macOS's job, `/System/Library/OpenDirectory`
  and the user database kept every program waiting at boot, our shell included.

Services of Recovery that the Simulator used or missed: `services-used.md`.
What each program needs on top of the base: `layers.md`.

## What Recovery already has

- 1.0 GB on disk, 225 launchd jobs, 681 libraries in its shared cache. Full
  macOS has 3,258, and Recovery's are a subset of them but for four small ones
  (AOSUILite, libemptyRecovery, a font list and an OpenGL stub).
- `sshd`, `mount_nfs`, `mount_virtiofs`, `mount_9p`, `AppleQEMUGuestAgent`,
  Perl, curl, tar, jq, codesign, hdiutil, diskutil. No Python, git, make, clang.
- `/Library`, `/private` and `/Users` are a 2.6 GB memory disk filled from
  `System/Library/Templates/Data` at each boot, so files put in that template
  show up there.

## What Xcode needs beyond that (static, from the binaries)

`tools/missing.py` follows every needed library from a program through Xcode's
own frameworks and the system's. "Optional" ones are weak links: the program
starts without them.

| Program | System libraries needed | Missing in Recovery | Optional ones missing |
|---|---|---|---|
| clang, ld, libtool | 165 | 0 | 198 |
| swift-frontend, swift-driver | 172 | 0 | 198 |
| xcodebuild (its own binary) | 175 | 0 | 204 |
| Swift Build service | 179 | 2 | 198 |
| simctl + CoreSimulator | 239 | 3 | 220 |
| CoreSimulator's services | 310 | 32 | 193 |
| actool, ibtoold (assets, storyboards) | 620 | 235 | 227 |
| xcodebuild with every plug-in it opened in a real build and test | 748 | 333 | 204 |

All of these are in the host's shared cache, so replacing Recovery's cache with
the host's supplies every one of them at once.

## Chroot check (host kernel and services, not a VM result)

`tools/chroot.sh` opens a Recovery root on the host and mounts Xcode into it
over NFS. This shows missing files only. Run 51430721232, 2026-12-23.

| Tried | Recovery as it is | With the additions below |
|---|---|---|
| clang, swiftc: compile and run a program | works | works |
| swiftc for the iOS Simulator | works | works |
| xcodebuild -version | works | works |
| xcodebuild build | `Library not loaded: /usr/lib/libdtrace.dylib` | app builds for iPhone (arm64, Release, unsigned) in 43 s; app, unit and UI tests build for the Simulator in 27 s |
| actool | `Library not loaded: CoreThemeDefinition` (first of several) | starts |
| simctl | `Library not loaded: AVFoundation` | loads, then stops: no CoreSimulatorService in the host's launchd for a chroot |
| Storyboard and asset catalog in the app | not tried | `iOS 18.5 Platform Not Installed`, because ibtool asks CoreSimulatorService |

Swift macros (`@Observable`) needed `OTHER_SWIFT_FLAGS=-disable-sandbox` in the
chroot: the compiler sandboxes the macro program and its answer was "malformed".
Plain `sandbox-exec` works there, so this is probably the chroot's changed
paths. To be checked in a VM.

## What to add, in order

| # | Addition | Size on disk | Gives | Seen to work |
|---|---|---|---|---|
| 1 | The host's shared cache in place of Recovery's (`CACHE=host tools/mkroot.sh`) | 1.8 GB instead of 0.35 GB | all 333 missing libraries | chroot |
| 2 | Host paths in `added.txt` (framework resources, MobileDevice and its three companions, the /usr/bin shims), `tools/addhost.sh` | 0.28 GB | xcodebuild, xcrun, actool start | chroot |
| 3 | Xcode 16.4, from a disk or read-only over NFS | 4.9 GB | the build | chroot, NFS |
| 4 | /Library/Developer/PrivateFrameworks and the device types | 30 MB | CoreSimulator | loads in chroot |
| 5 | One iOS runtime, plus its ready-made shared cache (made at first use otherwise) | 19 GB + 3.7 GB | storyboards, asset catalogs, the Simulator | not yet |
| 6 | Services, below | small | the Simulator | not yet |
| 7 | A Metal device in the VM, if the Simulator insists on one | - | drawing, UI tests | not yet |

Only `KeyRecoveryAssistant` in Recovery links one of the four libraries that the
host's cache lacks, so step 1 should not break Recovery's own services.

### Services

Service names found in CoreSimulator's and Xcode's binaries, against Recovery's
launchd jobs (`tools/services.py`). A name in a binary is only a candidate.

- CoreSimulator names 16; Recovery has 11, among them diskarbitrationd,
  configd, securityd, storagekitd, cryptexd, lsd and hdiejectd. Missing:
  Spotlight, `metadata.mds`, `cache_delete`, `oahd` (Rosetta) and the GPU
  debugger's `gputools.service.simulator`. None looks essential.
- Xcode names 27; Recovery has 12. The 15 missing serve Siri, games, the
  App Store, accessibility and device profiling, except
  `coresymbolicationd` (crash symbols) and `xctestd.remote.runner`.
- Recovery has a launchd job for `testmanagerd` but not the program. iOS tests
  use the one inside the iOS runtime; macOS UI tests would need it added.
- `CoreSimulatorService` is an XPC service that launchd starts in the caller's
  user domain, and it submits the root daemon `simdiskimaged` itself. Neither
  has a plist to install. Whether Recovery's launchd gives root such a domain
  is the first thing to check in a VM.
- During the reference test on the host, launchd started only `cvmsServ` (OpenGL,
  present in Recovery), `diagnosticd` and `roleaccountd` that could matter.

### Open risks, to settle in the VM

1. The user domain above, and `launchd_sim` starting without a login session.
2. `CoreSimulatorService` runs an AppKit main loop; it may want WindowServer.
3. Metal. On the runner the Simulator drew with Apple's paravirtual GPU
   (`AppleParavirtGPUMetal` opened by `SimMetalHost`). uvm-vmm has no such
   device, and Recovery lacks the driver (`AppleParavirtGPU.kext`). If software
   drawing isn't enough, the device can be built on Apple's
   ParavirtualizedGraphics framework, as QEMU's `apple-gfx-pci` does.
4. Memory: the runner has 14 GB in all.

## Reference on full macOS (the runner itself)

`xcodebuild test` of `app/` on iPhone 16, iOS 18.5: 3 XCTest and 1 Swift Testing
unit tests and 1 UI test pass, 8 min 43 s including the build and the
Simulator's first boot, while file tracing was on. The first build took 21 min
because the runner's disk reads slowly at first.

## Practical notes

- The runner's disk is slow on first reads and stalled for minutes while other
  jobs copied files or formatted a 70 GB image. Copying Xcode to a VM disk got
  nowhere in 5 minutes; NFS from the host reads only what is used.
- Attach Recovery images with `hdiutil -nomount` and mount the volume by name.
  With `-mountpoint`, the Preboot volume can land on the same folder.
- The host has only the x86_64h cache, so the VM's CPU must offer AVX2.

## Files

- `app/`: the test app (SwiftUI, asset catalog, storyboard, unit and UI tests).
- `added.txt`: host paths Recovery needs; names only, no Apple files.
- `tools/`: disks as lists of the Mac's files (`recovery.sh`, `mkmap.sh`,
  `demand.py`, `drop.txt`), the iPhone and the work disk (`iphone.sh`,
  `ios-off.txt`), the VM (`lib.sh`), inventory (`missing.py`, `services.py`,
  `trace.py`), and the chroot check (`chroot.sh`, `mkroot.sh` and their helpers).
- `guest/`: what runs in the VM: `mounts.sh` and `setup.sh`, `simboot.sh`,
  `app.sh` (build and test), `sign.sh`, `census.sh` (services that ran), and
  `probe.sh`, `stuck.sh`, `crashes.sh` for a test that hangs.
- `layers/`: recipes for uvm's three layers (compile, build, simulator), explained in
  `layers.md`; `tools/mklayer.sh` makes them, `tools/checklayers.sh` checks them on
  Linux, `tools/trylayers.sh` tries them on a Mac.
- `uvm-layer.json`, `services-used.md`: what Xcode's layer adds, and what it uses.
- `ci/live.sh`: keeps one runner and runs the scripts pushed to `live/`.
