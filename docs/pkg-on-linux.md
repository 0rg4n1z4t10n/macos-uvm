# Building uvm's PKG on Linux

The test app for Apple silicon comes from ubuntu-latest in 20 seconds since 25 December 2026. This is the plan for uvm's PKG, so that test builds need no Mac.

## What is in the PKG

| Part | Made of | On Linux |
|---|---|---|
| `uvm-vmm-core`, `uvm-start`, `apfs-volumes`, `smc-osk`, the guest's and host base's programs | C, for Hypervisor, vmnet, IOKit and CoreFoundation | zig with our own declarations, as in the test app. `vmm/ci/check.sh` already compiles them there on every push |
| `uvm-runner` | Go | already cross-compiled |
| Firmware, `opencore.img` | EDK II, OpenCore, a FAT disk | the firmware already comes from Linux; the FAT disk needs a writer in place of `hdiutil` |
| Signatures, two processors in one file | `codesign`, `lipo` | our own, from the test app |
| The PKG itself | an xar archive with a cpio archive and a list of files (BOM) | needs a writer in place of `pkgbuild` and `productbuild` |
| `uvm`, `uvm-agent`, `uvm-vmm` | 9,600 lines of Swift | see below |
| The Virtualization.framework backend | 1,500 lines of Swift with AppKit | see below |

## Swift

Ubuntu's runner has Swift 6.4.3, and its compiler can produce code for macOS. The standard library it needs for that comes with Swift's own open source toolchain for macOS (Apache-2.0, from swift.org). A program with tasks, task groups, strings and dictionaries compiles for both processors that way, with no file from Apple's SDK (run 51815677676). It hasn't run on a Mac yet.

What the toolchain doesn't have is Foundation: its Swift side is only in Apple's SDK. `vmm/ci/swift-macos/try.sh` builds without it (its log is on the branch `vmm-logs/swift-macos`, the programs are the artifact `swift-programs-from-linux`). Since 25 December, 17:57 UTC, `uvm`, `uvm-agent` and `uvm-vmm` compile and link for Intel Macs on Ubuntu in about 3 minutes, from the same sources as on a Mac.

| Part | Where it comes from |
|---|---|
| Files, addresses, JSON, dates | [swift-foundation](https://github.com/swiftlang/swift-foundation) 6.0.3, its smaller half, unchanged; later versions ask for macOS 15 or 27 |
| Programs, pipes, file handles, threads, locks, signals, text, regular expressions, property lists | `foundation`, about 1,000 lines of ours |
| Web requests, the keychain | macOS's own NSURLSession and Security, through `system/system.m` |
| Compression, the C library | our declarations over zig's headers |
| ArgumentParser, Yams, swift-collections | their pinned sources; Yams without its half that writes |

try.sh changes uvm's sources in one way: `(path as NSString).expandingTildeInPath` and `.lastPathComponent`, eight places, become calls of our own.

**How it is checked:** `checks/main.swift` asks Foundation what uvm asks of it. Compiled with our Foundation and with the open source one of Ubuntu's Swift, all 109 answers that need no macOS are alike. The other 60, about files, programs, threads and web requests, are compared with Apple's Foundation on the Mac that checks release 0.0.8, together with the installed PKG and a short round trip by the programs from Linux.

**The first try on a Mac** (25 December, with release 0.0.8, run 51836127117): Installer takes the PKG from Linux, and `uvm` in it runs. The Swift programs stopped at their first use of a type. The cause was zig's linker: with `-dead_strip` it took the part of a Swift type that follows the type's own symbol for unused and left it out. 105 of 546 types in a test program were broken. Ubuntu's `ld64.lld` keeps them all, so it links now, and `metadata.py` checks each program for this. A Mac hasn't run the new ones yet.

**What is open:**

- No program built this way has worked on a Mac yet.
- swift-foundation is compiled without the check that every call exists in macOS 14. macOS 26 comes first.
- Messages of failed file operations have other words than Apple's.
- A program is about 10 MB, most of it swift-foundation.
- Apple silicon: the backend below, then the same build for arm64.

The Virtualization.framework backend is Objective-C underneath, so its calls move to a C interface with an Objective-C file behind it, as in the test app.

## Order

1. **Everything but Swift**, and the PKG writer. Done on 25 December: a patch for uvm's branch, 81 s on ubuntu-latest (run 51818046965), not installed on a Mac yet. The Swift programs come from the last Mac build as long as `Sources`, `Package.swift` and `vmm/launcher` are unchanged. 33 of the last 80 commits left them alone.
2. **uvm, uvm-agent and uvm-vmm** for Intel, with our Foundation module. They compile and link since 25 December. First try on a Mac, 26 December, macOS 26, with release 0.0.10: `uvm` starts, gives its version and the same help as the Mac's build, and our Foundation gives 57 of the first 58 lines (of 175 in the check) as Apple's does. The one that differs writes the same number with fewer digits (0.1, where Apple writes 0.10000000000000001). Then the check crashes on reading a property list. Cause, found in the source and then seen on Linux: a property list with a date asks for the ISO 8601 calendar, which in Swift 6.0.3's Foundation is in the half that needs ICU and that we leave out. `try.sh` takes the Gregorian calendar there, which gives the same days since 1582. The Linux check had missed it because it ran against the newer Foundation of the runner; `checks/pinned.sh` now builds the one we ship and stops the run at any difference. No VM has run with these programs so far.
3. **The Virtualization.framework backend**, for Apple silicon.

## What a Mac still does

- Installs the PKG and runs uvm's check on Apple's hypervisor, once per release. A release takes three Mac jobs today: build, check, and a check on macOS 26 that blocks nothing. The first goes.
- Tests of code that calls macOS itself: vmnet, the keychain, the window.
- Boot times.

## If step 2 fails

A Mac compiles the Swift programs when they change, and nothing else. Rewriting uvm in Go would also remove the Mac, but it would stop other work on uvm for longer than it saves.
