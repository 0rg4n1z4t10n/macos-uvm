# Xcode in macOS Recovery

Question (Pedro, 2026-12-23): can macOS Recovery, booted as a small VM, compile
and test an iOS project with Xcode, what has to be added to it, and what needs
full macOS instead?

Status: the inventory below was taken on a full macOS host. **Nothing here has
run inside a booted Recovery VM yet.** Results from a VM will be marked as such.

Setup: GitHub's `macos-15-intel` runner, Xcode 16.4, iOS 18.5 Simulator. The
runner and its Recovery image are the same macOS build, 15.8.3 (24H241). Xcode,
the runtimes and Recovery come from the runner each time; none of Apple's files
are stored in this repository, in artifacts or in a registry.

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
