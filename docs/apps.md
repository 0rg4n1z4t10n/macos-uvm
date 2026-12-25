# Developer tools and apps on the recovery base

What each tool needs on top of the smallest macOS we have: Apple's recovery system, 15.8.3 (24H241), started without Apple's services. One recipe per
tool in [layers/](../layers/README.md). 25 December 2026.

The table's State says how far each one is:

- **In the VM:** the recipe made its layer in the VM on one of GitHub's Intel Macs and its test script ran there, so many checks passed. Runs: session 2, 51754281384; session 3, 51778248213; session 4, 51790392927; the logs are on `vmm-logs/RUN-tools`.
- **Fix written:** the cause is taken from the log or the tool's source and the fix is tried on Linux as far as that goes. The next Mac session has to confirm it.
- **Analysed:** the maker's macOS builds for both kinds of Mac were read on Linux (libraries, oldest macOS, signatures, commands they call) and compared with the whole list of what recovery
  has, taken from it on 25 December: 927 library files and 504 commands. The test script passed with a Linux copy of the same tool, sometimes an older version. That shows the test is right, not that the Mac build runs.

## Command-line tools

| Tool | Version | Added to the base | Size on disk, Intel / ARM | Needs macOS | State | What fails or is open |
|---|---|---|---|---|---|---|
| Node.js, npm | 26.15.1 | a line that keeps programs from setting their title: npm does so first, node then asks Apple's LaunchServices, which recovery lacks, and ends | 236 / 233 MB | 13.5 | **in the VM, 9 of 9** | npm packages with C++ parts need the `cc` layer and `python` |
| Python, uv | 3.14.11, 0.14.0 | nothing but the tool (standalone build) | 115 / 98 MB | 10.15 / 11 | **in the VM, 14 of 14** | uv asks Apple's certificate service (`trustd`), which isn't there, so the layer's `SSL_CERT_FILE` points it to the certificates that curl uses. `curses.panel` (`libpanel` missing); tkinter needs windows; `uvm push` refuses `ctypes/macholib/dyld.py` because of its name |
| Go | 1.27.5 | two settings (`SSL_CERT_FILE`, `GODEBUG`), so that it checks servers itself; `cc` for cgo | 265 / 255 MB | 13 | **in the VM, 9 of 9** with `cc` | programs built with a Go older than 1.27 ask Apple's `trustd` about servers; they need the certificate services as a layer, which works (session 3) |
| Rust, Cargo | 1.101.0 | `cc` as its linker | 530 / 454 MB | 13.1 to 14 | **in the VM, 9 of 9** with `cc` | without `cc`: `cargo check` and Clippy only |
| Java (Temurin) | 25.0.5.1 | nothing but the tool; for drawing a stand-in for `JavaRuntimeSupport` | 195 / 254 MB | 11 | **in the VM, 7 of 8** | text came out empty: the fonts are there and CoreText draws them, but Java measures glyphs with the missing framework. Fix written: the stand-in does that part with CoreText (`java/own`). Sound (`CoreMIDI` missing); windows |
| Git, Git LFS | 2.56.1, 3.8.1 | a self-contained build of Git (GitHub Desktop's); recovery has none | 116 MB, 120 on ARM | 13 | **in the VM, 12 of 12** | no keychain helper |
| CMake, Ninja | 4.5.2, 1.13.2 | nothing but the tool | 145 MB, both in one | 11 | **in the VM, 10 of 10** with `cc` | compiling needs `cc`; Xcode projects need Xcode |
| Ruby | 3.4.13 | `basics` (`install`, `libffi`), `cc` for gems with C parts; Ruby's own static library made readable for zig's linker | 71 / 66 MB | 15 / 14 | **in the VM, 11 of 11** with `cc` | nothing found |
| CocoaPods | 1.17.0 | Ruby, 48 gems of which 3 are compiled during the build, `git` | about 80 MB with Ruby | 15 / 14 | **not made in the VM yet**; test 5 of 5 on Linux | the build stopped at two of its gems, for the same linker fault; same fix. Building the app needs Xcode |
| fastlane | 2.243.0 | Ruby, 107 gems of which 7 are compiled during the build | about 145 MB with Ruby | 15 / 14 | **not made in the VM yet**; test 5 of 5 on Linux | the same, at five gems; same fix. Notifications (`UserNotifications` missing); its script for signing an app again calls `openssl`, which recovery lacks; building, signing and TestFlight need Xcode |
| Homebrew | 7.0.22 | its own Ruby 4.0.10, `git`, `basics` with `libffi`, `cc` on Intel, a writable `/usr/local` | 67 MB | 11 | **in the VM, 9 of 9** | it installs, runs and removes packages (`jq`, `xcbeautify`). It runs as root thanks to `/var/run/.dockerenv`. On Intel it installs nothing without a compiler in Apple's place (`homebrew-setup` puts `cc` or `clt` there), and has 2,514 of its 8,803 packages complete, not Node, Git, Python or CMake; on ARM 8,618. `uvm push` refuses `dyld.rb` because of its name |

Two layers of our own fill what recovery lacks for nearly all of them:

| Layer | What it adds | Size | State |
|---|---|---|---|
| `basics` | gzip, bzip2, xz, zstd, zip, make, rsync, du, sha256sum and its family, compiled from source; `shasum` and `sudo` as short scripts; diff, cmp, patch, base64, readlink, realpath, install, timeout, tac. New: the library `libffi`, for Ruby and Homebrew | 5 MB, 4 on ARM | **in the VM, 21 of 21** |
| `cc` | a C and C++ compiler without Apple's SDK: zig 0.17.1's clang with its own headers, and `cc`, `clang`, `ar`, `strip`, `xcrun` as Rust, Go, CMake and RubyGems call them | 359 MB with the C++ library, built once | **in the VM, 14 of 14:** C, C++, libraries, and a program that uses CoreFoundation. Rust, cgo and CMake work with it in the VM; needs macOS 15 |

`cc` is not for code that includes headers of Apple's frameworks, nor for Swift. That needs `clt`, a third layer that copies Apple's Command Line Tools from your own Mac and must stay on your Macs, or Xcode.

### What recovery lacks that workflows expect
- **Commands:** zsh, git, gzip, bzip2, xz, zstd, zip, shasum, openssl, python3, ruby, sudo, du, rsync, make, diff, cmp, patch, base64, readlink, install, iconv, ssh-keygen, osascript, open, xcrun, xcode-select, clang, file, nm, otool, lipo, dscacheutil. It has bash 3.2, tar,
  unzip, curl, jq, perl without Socket, Fcntl, Time::HiRes and Digest::SHA, ssh, codesign, hdiutil, ditto and plutil.
- **A user database service:** opendirectoryd isn't running. Python and Go find root's name without it; new users need the `accounts` layer.
- **A place for `/usr/local`:** it lies on the system disk, which is read-only and has no space left either: the first session failed there. Homebrew's Intel packages work nowhere else, so `homebrew-setup` asks `uvm-init writable /usr/local` (bases from 040f874e on; Homebrew passes with it), and else puts a small file system in memory over it, with links to the work disk, which worked in sessions 2 and 3.
- **Signature checks:** Node and uv are signed with their makers' Developer IDs and the hardened runtime. In 0.0.5, where the checks are on, such programs need Apple's
  signature service, which the base doesn't start. With the checks off they start (session 2).
- **A certificate service:** programs that ask macOS whether to trust a server, such as Go's and uv, get error -26276. Those with their own list or OpenSSL (curl, Python, Node, Java, Git, Ruby) work.

## Browsers without a window: Playwright

Playwright 1.66.1 brings its own builds of three browsers, 929 MB (Intel) and 883 MB (ARM) together. The test clicks a button and takes a picture in each; it passes on
Linux. All three link frameworks that recovery lacks, so none can start on the plain base:

| Browser | Lacks |
|---|---|
| Chromium 161 (headless shell) | AVFAudio, AVFoundation, AuthenticationServices, CoreHaptics, CoreMIDI, CoreML, CoreMediaIO, ForceFeedback, GameController, MediaPlayer, MetalKit, Quartz, Vision |
| Firefox 162 | AVFoundation, AddressBook, AuthenticationServices, CoreMIDI, MediaPlayer, MetalKit, Vision |
| WebKit 27.2 | GroupActivities, WritingTools, `libswiftMetal` |

These are for cameras, sound, printing and AI, which a page without them doesn't use. So `layers/tools/stubs.py` makes empty stand-ins: libraries of our own with the same names, holding only the symbols that the browser asks for,
where every function returns nothing. Whether the browsers run on them is for the Mac. The other way is macOS's full library file, 4.1 GB more.

## Docker, Podman and the Android emulator

They need a VM inside our VM, and that works on neither kind of Mac. On Intel our VMM hides the processor's virtualization from the guest, and emulating it would take months. On Apple silicon Apple
supports it for Linux guests only, on the M5 Max too. Sources and the ways around: [nested-vms.md](nested-vms.md).

| Tool | In the VM | Instead |
|---|---|---|
| Docker Desktop, `podman machine`, Colima, Apple's `container` | no | a small Linux VM beside the macOS VM, started by `uvm`, its Docker socket passed in over vsock |
| `docker` and `podman` clients | should work: only 4 common Apple libraries. Docker 29.10.2 is 35 MB; Podman 6.2.1 has no build for Intel Macs | |
| Android emulator | no | on the host with `adb` in the VM, or Android as a container in that Linux VM |
| Android SDK tools, Gradle, lint, `adb` | Java and `adb` should work: Android Studio's files lack only sound, `libffi` and `libpanel`, both for its debugger's Python | |

## Apps with windows

Read on Linux only. They also need Apple's window server and a screen, which the window work brings. "Lacks" are the frameworks that the app can't start without; the same small group
comes back in all of them, so one set of stand-ins or one macOS library file serves them all.

| App | Version | Size | Needs macOS | Lacks | Without a window |
|---|---|---|---|---|---|
| Firefox | 162.0.2 | 556 MB | 11 on ARM, 10.15 on Intel | AVFoundation, AddressBook, AuthenticationServices, CoreMIDI, MediaPlayer, MetalKit, Vision | `--headless` opens pages and takes pictures |
| Google Chrome | 159 | 793 MB | 13 | the 13 of Playwright's Chromium, LocalAuthenticationEmbeddedUI, SafariServices, UserNotifications | `--headless`, the same |
| Visual Studio Code | 1.151.1 | 1.5 GB | 15 | the same 13, QuickLookUI, StoreKit, UserNotifications | its command line, extensions and Node.js |
| Zed | 1.33.0 | 234 / 201 MB | 12 | AVFAudio, AVFoundation, MetalKit, UserNotifications | `--version` only; it draws with Metal |
| Android Studio | Rabbit 3 patch 1 | 3.5 GB | 13.3, 26 for one part on ARM | nothing it starts with; sound, and Python in the debugger | its SDK tools |
| MacPorts (no window) | 2.12.7 | 29 MB | one build per macOS | nothing; lives in `/opt/local`, compiling ports needs `cc` or `clt` | all of it |

Firefox, Chrome, VS Code, Zed and MacPorts have recipes. The stand-ins for the four apps compile on Linux, with only the symbols that each app asks for; whether the apps accept them
is for the Mac's fourth session. The tests of Firefox and Chrome pass with their Linux builds. Those of VS Code, Zed and MacPorts can only run in the VM.

All of them are signed with the hardened runtime, which makes macOS ignore the setting that points a program to stand-ins. With them, an app has to be signed again in the VM.

Safari, Xcode and the iOS simulators are worked on separately.

## May a layer with it be published?

Nothing is published yet. Two rules hold for every layer: a program under the GPL or a similar licence goes out only with its exact
source offered beside it, and a closed app never goes into a public layer. Our reading of each licence, not legal advice:

| Layer | Licence of what's in it | Public layer |
|---|---|---|
| `node` | Node.js: MIT, with the licences of the parts it includes in its `LICENSE`; npm: Artistic 2.0 | yes, with the licence texts |
| `python` | CPython: PSF 2.0; the build: MPL 2.0, python-build-standalone; uv: MIT or Apache 2.0 | yes, with the licence texts |
| `go` | BSD 3-clause | yes |
| `rust` | MIT or Apache 2.0, LLVM: Apache 2.0 with exception | yes |
| `cmake` | CMake: BSD 3-clause; Ninja: Apache 2.0 | yes |
| `ruby` | Ruby or BSD 2-clause, with OpenSSL (Apache 2.0) and libyaml (MIT) inside | yes |
| `cocoapods`, `fastlane` | both MIT; their gems nearly all MIT, Ruby, BSD or Apache 2.0 | after a check of every gem |
| `homebrew` | BSD 2-clause; its Ruby as above | yes; what it installs has its own licences |
| `macports` | BSD 3-clause | yes; the same |
| `git` | Git: GPL 2; Git LFS: MIT | only with Git's source beside it |
| `java` | OpenJDK: GPL 2 with the Classpath exception; our stand-in in it is our own code | only with its source beside it |
| `basics` | gzip, make, coreutils, diffutils, patch, rsync: GPL 3 or later; zstd: BSD or GPL 2; xz: 0BSD; bzip2: its own BSD-like one; zip: Info-ZIP; libffi: MIT | only with the file that `basics/sources.sh` makes: every source as we built it, with the scripts |
| `playwright` | Playwright: Apache 2.0; Chromium: BSD 3-clause and others; WebKit: LGPL 2.1 and BSD; Firefox: MPL 2.0 | only with the sources of WebKit and Firefox beside it, both changed by Playwright |
| `firefox` | MPL 2.0; the name and logo are Mozilla's trademarks, which allow passing on unchanged copies only. Our layer adds stand-ins | recipe only, to be safe |
| `zed` | GPL 3 or later | only with its source beside it |
| `cc` | zig: MIT; clang and LLVM: Apache 2.0 with exception; of its 574 macOS headers 455 have Apple's open source licence and 57 none that we could find | no, until the 57 are sorted |
| `chrome`, `vscode` | closed: Google's and Microsoft's terms (Microsoft's build of VS Code; its source is MIT) | no, recipe only |
| `clt` | Apple's Command Line Tools, copied from your own Mac | no, never |
| Android Studio and SDK | Google's terms | no, recipe only |
| `svc` | copies of Apple's job files, made from the recovery image | no, never |

A layer that is published has to carry the licence texts of what's in it. Looked up in the layers' files on 25 December: `node`, `python`, `go`, `java`, `cc`, `ruby`, `homebrew` and the gems have theirs; `rust`, `git`, `cmake`, `macports`, `playwright` and uv in `python` don't, because the download lacks them or the recipe removes the documentation. Their recipes have to add them first.

## What helped

Open source and research behind these layers, for the project's list of credits. "Used" means that the program is in a layer or did part of the work, "read" that we learned from it and wrote our own.

| Name | Licence | What for |
|---|---|---|
| [Zig](https://ziglang.org) and [LLVM](https://llvm.org) | MIT; Apache 2.0 with exception | used: the `cc` layer, and all that we compile for macOS on Linux |
| [python-build-standalone](https://github.com/astral-sh/python-build-standalone), [uv](https://github.com/astral-sh/uv) | MPL 2.0; MIT or Apache 2.0 | used: `python` |
| [dugite-native](https://github.com/desktop/dugite-native) | MIT (the build scripts), GPL 2 (Git) | used: Git as one folder that runs anywhere |
| [rv-ruby](https://github.com/spinel-coop/rv-ruby) | not looked up yet | used: Ruby as one folder |
| [Homebrew](https://github.com/Homebrew/brew) | BSD 2-clause | used and read: how it treats root, Git and the sandbox; `homebrew/install.sh` changes one path in it |
| [libffi](https://github.com/libffi/libffi) | MIT | used: built from source for Ruby and Homebrew |
| [libuv](https://github.com/libuv/libuv) | MIT | read: what setting a process's title does on macOS |
| [Go](https://go.dev) | BSD 3-clause | read: `crypto/x509`, when `SSL_CERT_FILE` counts |
| [OpenJDK](https://openjdk.org) | GPL 2 with the Classpath exception | read, not copied: how Java calls the framework that our stand-in replaces |
| [Ruby's mkmf](https://github.com/ruby/ruby) | Ruby or BSD 2-clause | read and run on Linux, to find why gems didn't compile |
| GNU [coreutils](https://www.gnu.org/software/coreutils/), [make](https://www.gnu.org/software/make/), [gzip](https://www.gnu.org/software/gzip/), [diffutils](https://www.gnu.org/software/diffutils/), [patch](https://savannah.gnu.org/projects/patch/); [rsync](https://rsync.samba.org) | GPL 3 or later | used: `basics` |
| [bzip2](https://sourceware.org/bzip2/), [xz](https://github.com/tukaani-project/xz), [zstd](https://github.com/facebook/zstd), [Info-ZIP](https://infozip.sourceforge.net) | see above | used: `basics` |
| [bash 3.2](https://www.gnu.org/software/bash/) | GPL 2 or later | used on Linux only, to run the scripts as recovery would |
| hfsprogs and gdisk, from Debian | Apple's open source licence; GPL 2 | used on Linux only, to make empty HFS+ disks |

What was read about VMs inside VMs is listed with links in [nested-vms.md](nested-vms.md).

## What the Mac session has to show

One Intel Mac at a time, one VM at a time, in sessions of up to 45 minutes (`layers/mac/live/`, started by `.github/workflows/tools-mac.yml`):

1. Done in sessions 1 and 2: the list of recovery's commands and libraries, and the layers and tests above.
2. Done in session 3: with Apple's certificate services as a layer (the control channel stream's recipe `runner`: `trustd`, `securityd`, `dirhelper`), uv and Go work with no setting at all, and the switch to launchd in a running VM works.
3. Session 4, first Mac, done: Homebrew, Node, Go and Ruby pass every check. Recovery has 83 MB of fonts, 130 families, and draws text in the VM without Apple's font service. Then the Mac was lost; the next goes on with Java's text, CocoaPods and fastlane.
4. Session 4: the browsers and the rest of this list. In session 3 Playwright's test failed with Node, and the downloads of Firefox and Chrome stopped at a fault of our script.
5. Playwright's browsers, Firefox, Chrome, VS Code's command line and Zed start on the empty stand-ins, and MacPorts installs a package.
6. Apple's Command Line Tools from the Mac compile Swift in the VM.
7. `uvm build` with the published PKG makes the same Node layer, and what a program that uses the processor's `vmcall` instruction does to the VM.

## What would make recipes simpler in `uvm`

- A `fetch` step with address and SHA-256, done on the host. Today `layers/tools/fetch.sh` has to run before `uvm build`.
- `env` and links in `uvm-layer.json`. Today a layer's settings are in an `env.sh` that the user has to source.
- Other layers attached while one is built, so that CocoaPods and fastlane needn't carry a compiler along and drop it again.
- A writable `/usr/local`, for Homebrew on Intel. Bases with `uvm-init writable` (KVM stream, 040f874e) have it: one call makes the folder writable and costs nothing before. On older ones `layers/homebrew/setup.sh` copies what is there to the work disk, mounts a 32 MB file system
  in memory over `/usr/local` (`mount_tmpfs -s 33554432 /usr/local`), copies the old content back, and links `bin`, `etc`, `include`, `lib`, `opt`, `sbin`, `share`, `var`, `Cellar`, `Caskroom` and `Frameworks` to
  folders on the work disk. The mount and the links worked in session 2. As a setting of the image, process 1 could do the same before the first command, with the folder's disk named in `uvm.yaml`.
- `uvm push` refuses every path with "dyld" in it. Python and Homebrew each have a harmless file with that name.
