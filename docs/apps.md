# Developer tools and apps on the recovery base

What each tool needs on top of the smallest macOS we have: Apple's recovery system, 15.8.3 (24H241), started without Apple's services. One recipe per
tool in [layers/](../layers/README.md). 25 December 2026.

**Nothing here has run in the VM yet.** "Analysed" means: the maker's macOS builds for both kinds of Mac were read on Linux (libraries, oldest macOS, signatures, commands
they call), compared with what recovery holds, and the recipe's test script passed with the Linux build of the same tool. The base list is
incomplete: recovery has 681 of macOS's 3,258 cached libraries, and we know 443 of the missing ones by name. A library that is on neither list counts as unknown. The first
script of the Mac session (`layers/mac/live/001.sh`) takes the full list.

## Command-line tools

| Tool | Version | Added to the base | Size on disk, Intel / ARM | Needs macOS | State | What fails or is open |
|---|---|---|---|---|---|---|
| Node.js, npm | 26.15.1 | nothing but the tool | 236 / 233 MB | 13.5 | analysed, test 9 of 9 | npm packages with C++ parts need the `cc` layer and `python` |
| Python, uv | 3.14.11, 0.14.0 | nothing but the tool (standalone build) | 109 / 98 MB | 10.15 / 11 | analysed, test 14 of 14 | `curses.panel` (`libpanel` missing); tkinter needs windows; `uvm push` refuses `ctypes/macholib/dyld.py` because of its name |
| Go | 1.27.5 | nothing but the tool | 261 / 255 MB | 13 | analysed, test 9 of 9 | cgo needs `cc` |
| Rust, Cargo | 1.101.0 | `cc` as its linker | 531 / 454 MB | 13.1 to 14 | analysed, test 9 of 9 with a C compiler | without `cc`: `cargo check` and Clippy only |
| Java (Temurin) | 25.0.5.1 | nothing but the tool | 192 / 254 MB | 11 | analysed, test 8 of 8 | sound (`CoreMIDI` missing); windows; whether text can be drawn without Apple's font service is for the Mac |
| Git, Git LFS | 2.56.1, 3.8.1 | a self-contained build of Git (GitHub Desktop's); recovery has none | 116 / 120 MB | 13 | analysed, test 12 of 12 | no keychain helper |
| CMake, Ninja | 4.5.2, 1.13.2 | nothing but the tool | 140 MB, both in one | 11 | analysed, test 10 of 10 | compiling needs `cc`; Xcode projects need Xcode |
| Ruby | 3.4.13 | nothing but the tool (portable build); `cc` for gems with C parts | 63 / 66 MB | 15 / 14 | analysed, test 9 of 10; Bundler wasn't on the Linux machine | `fiddle` (`libffi` missing), which few programs use |
| CocoaPods | 1.17.0 | Ruby, 48 gems of which 3 are compiled during the build, `git` | about 80 MB with Ruby | 15 / 14 | analysed, test 5 of 5 | building the app needs Xcode |
| fastlane | 2.243.0 | Ruby, 107 gems of which 7 are compiled during the build | about 145 MB with Ruby | 15 / 14 | analysed, test 5 of 5 | notifications (`UserNotifications` missing); its script for signing an app again calls `openssl`, which recovery lacks; building, signing and TestFlight need Xcode |
| Homebrew | 7.0.22 | its own Ruby 4.0.10, `git`, a writable `/usr/local` | 58 MB | 11 | analysed, test 8 of 8 | BREWFAIL |

Two layers of our own fill what recovery lacks for nearly all of them:

| Layer | What it adds | Size | State |
|---|---|---|---|
| `basics` | gzip, bzip2, xz, zstd, zip, make, rsync, du, sha256sum and its family, compiled from source; `shasum` and `sudo` as short scripts | BASICSIZE | BASICSTATE |
| `cc` | a C and C++ compiler without Apple's SDK: zig 0.17.1's clang with its own headers, and `cc`, `clang`, `ar`, `strip`, `xcrun` as Rust, Go, CMake and RubyGems call them | 275 MB, and the C++ library built once | test 12 of 12 on Linux; programs for macOS from C, C++, Rust, cgo and CMake projects link there; needs macOS 15 |

`cc` is not for code that includes headers of Apple's frameworks. That needs Apple's Command Line Tools from your own Mac, or Xcode.

### What recovery lacks that workflows expect
- **Commands:** zsh, git, gzip, bzip2, xz, zstd, zip, shasum, openssl, python3, ruby, sudo, du, rsync, make, xcrun, xcode-select, clang, file, dscacheutil. It has bash 3.2, tar,
  unzip, curl, jq, perl without Socket and Fcntl, ssh, codesign, hdiutil, ditto and plutil.
- **A user database service:** opendirectoryd isn't running. Whether `getpwuid` answers from `/etc/passwd` is a question for the Mac; the tests of Python, Ruby and Go ask.
- **A place for `/usr/local`:** it lies on the read-only system disk. Homebrew's Intel packages work nowhere else, so `homebrew-setup` opens the VM's own copy for a moment.
- **Signature checks:** Node and uv are signed with their makers' Developer IDs and the hardened runtime. In 0.0.5, where the checks are on, such programs need Apple's
  signature service, which the base doesn't start. With the checks off, the coming default, they should start.

## Browsers without a window: Playwright

PLAYWRIGHT

## Docker, Podman and the Android emulator

They need a VM inside our VM, and that works on neither kind of Mac. On Intel our VMM hides the processor's virtualization from the guest, and emulating it would take months. On Apple silicon Apple
supports it for Linux guests only, on the M5 Max too. Sources and the ways around: [nested-vms.md](nested-vms.md).

| Tool | In the VM | Instead |
|---|---|---|
| Docker Desktop, `podman machine`, Colima, Apple's `container` | no | a small Linux VM beside the macOS VM, started by `uvm`, its Docker socket passed in over vsock |
| `docker` and `podman` clients | should work: only 4 common Apple libraries. Docker 29.10.2 is 35 MB; Podman 6.2.1 has no build for Intel Macs | |
| Android emulator | no | on the host with `adb` in the VM, or Android as a container in that Linux VM |
| Android SDK tools, Gradle, lint, `adb` | ANDROID | |

## Apps with windows

WINDOWAPPS

Safari, Xcode and the iOS simulators are worked on separately.

## May a layer with it be published?

Nothing is published yet. Our reading of each licence, not legal advice:

| May be, with its licence text | May be, with the source code offered beside it | Not |
|---|---|---|
| Node, Python, uv, Go, Rust, Git LFS, CMake, Ninja, Ruby, CocoaPods, fastlane, Homebrew, MacPorts, Docker's client, Playwright and Chromium | Git, Java (Temurin), gzip, make, rsync, coreutils, Firefox, WebKit, Zed | Google Chrome, Visual Studio Code (Microsoft's build), Android Studio and SDK: their terms forbid passing them on. The recipe is published, the layer stays on the user's Mac |

`cc` stays unpublished until its headers are sorted: of 574 macOS headers that zig ships, 455 carry Apple's open source licence and 57 no open licence that we could find.
