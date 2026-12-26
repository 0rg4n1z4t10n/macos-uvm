# Xcode and iOS builds: what Recovery can do, and what needs full macOS

macOS Recovery 15.8.3 in a VM, Xcode 16.4, iOS 18.5 Simulator, on GitHub's `macos-15-intel`. State: 26 December 2026.
"Seen" means that it ran in a booted Recovery VM; the script's number leads to its log: up to 798 on `vmm-logs/51729042549-xcode`, from 800 on `vmm-logs/51899910662-xcode`.

**In short:** building, signing, unit tests and UI tests of an iOS app all work in Recovery. None of it needed an installed macOS. It needs
files that Recovery leaves out, mainly the full library cache, and they come from the Mac that runs the VM.

## Works

| What | Seen | Added to Recovery |
|---|---|---|
| `swiftc`, `clang` for macOS, iPhone and the Simulator | yes, 708 | only Xcode, as a disk: 11.6 GB |
| `xcodebuild`: an app for iPhone with storyboard and asset catalog, unsigned | yes, 57 s (632, run 51673501263), 170 s on a slower Mac (797) | macOS's library cache, 4.1 GB; 91 files and folders, 0.76 GB; CoreSimulator, 30 MB; the iOS runtime, 20.7 GB, and its library cache, 3.7 GB, because `ibtool` and `actool` ask for them |
| The app and its tests for the Simulator | yes, 101 s (793) | the same |
| iPhone Simulator, without a window, a login or a graphics card | yes, home screen after 353 and 450 s the first time in a VM, 227 to 297 s after that (793, 794, 808, 809) | launchd with 52 of Recovery's own services, started when asked for; a normal user; 0.5 to 1 GB for the iPhone |
| Unit tests, XCTest and Swift Testing | yes, 4 of 4 (793, 794, 808, and three sessions before) | nothing more |
| UI tests: start the app, tap, read the result | yes, in three VMs (793, 808, 809), once the iPhone has calmed down | nothing more; `guest/settle.sh` waits for it |
| An archive (`xcodebuild archive`), unsigned | yes (802) | nothing more |
| A Metal shader compiled into a library | yes (802) | nothing more |
| A Swift package for macOS: built, tests run | yes (802) | nothing more |
| The debugger: breakpoint, stack, go on | yes (802) | nothing more |
| `notarytool`, `stapler`, `xcresulttool` | start (802); nothing was uploaded | nothing more |
| `git`, `devicectl` | start (810) | nothing; zsh, which `devicectl` is written for |
| Signing ad hoc | yes, macOS and iOS (632) | nothing |
| Signing with a certificate from a `.p12` in a keychain of its own | yes, a macOS program and the iPhone app; both verify (793) | nothing. The certificate was our own, so not Apple's chain |

None of the additions is copied on the Mac that runs the VM: the disks are lists of that Mac's own files. Only the iPhone's 0.5 to 1 GB are.

**The VM's start** hardly changes: first command after 2.7 to 4.1 s with Recovery alone and 3.5 to 5.3 s with everything (three starts each, in turns, 792).

**One job from start to end,** with the `simulator` layer in a fresh VM on GitHub's Mac (808): ready after 50 s, app and tests built in 137 s, iPhone up in 227 s and calm
after 94 s more, unit tests 141 s, UI test 144 s.

## Doesn't work, or only partly

| What | Why | Way out |
|---|---|---|
| Names of servers (`github.com`) with Xcode's layer, so no packages from the network | the VM has its address, but Apple's `mDNSResponder` takes the lookups over from our own service and doesn't know the server for them (inferred) | `spec.sh` leaves Apple's out when ours is in; not tried yet. GitHub's jobs in our runner images, which have none of Apple's services, do reach the network |
| `altool`, the older way to upload to App Store Connect | misses a file of its own, `Defaults.properties` | not found yet |
| Instruments' recorder, `xctrace` | starts with Instruments' libraries, then doesn't answer within 70 s | not looked into |
| Trusting a certificate of one's own (`security add-trusted-cert`) | it wants an administrator's confirmation, and nobody can give one without a login window | not needed for signing by name; Apple's own certificates lead to a root that Recovery trusts |
| User names from numbers (`getpwuid`) | Recovery's `opendirectoryd` doesn't offer that service | none needed so far: `xcodebuild` asks 1,100 times a run and goes on |
| Metal on a graphics card | the VM has none, `MTLCreateSystemDefaultDevice` gives nothing (808); iOS draws in software | a paravirtual card as in Apple's own VMs. Apps that need Metal can't be tested until then |
| Sound, camera, Bluetooth, real iPhones over USB | the VM has no such devices | full macOS in our VM would lack them too |

## Needs full macOS

Nothing that was tried. What Recovery lacks, and a file can't bring back as easily, matters for work that isn't an iOS build:

- **UI tests of macOS apps** need a window server, a login session and `testmanagerd`, which Recovery has only as a job without its program. Not tried.
- **Xcode's own window** needs the same. Not tried.

## Not tried

Provisioning profiles and automatic signing, uploading to App Store Connect, notarizing: all need an Apple account. Runtimes other than iOS 18.5, Xcode other than 16.4, and an Apple silicon Mac.

## What it takes on a runner

- 4 processors and 6 GB of memory. With 9 GB GitHub's Mac, which has 14, falls silent.
- Build first, then start the iPhone: beside a starting iPhone the build takes three times as long.
- The iPhone's 5 to 6 minutes are GitHub's Mac being a VM itself: most of the time goes into leaving our VM for its monitor (`README.md`, "Where the time goes"). On a real Mac most of it should
  go away. Nobody has measured that.
- 240 of iOS's 360 services are left out. How to find out which may go: `README.md`, "Where the time goes".
