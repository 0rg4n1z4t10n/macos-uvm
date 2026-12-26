# Developer tools and apps on the recovery base

What each tool needs on top of the smallest macOS we have: Apple's recovery system, 15.8.3 (24H241), started without Apple's services. One recipe per
tool in [layers/](../layers/README.md). 26 December 2026.

The table's State says how far each one is:

- **In the VM:** the recipe made its layer in the VM on one of GitHub's Intel Macs and its test script ran there, so many checks passed. Runs: session 2, 51754281384; session 3, 51778248213; session 4, 51790392927; session 5, 51900139653; session 6, 52008338483; the logs are on `vmm-logs/RUN-tools`.
- **Fix written:** the cause is taken from the log or the tool's source and the fix is tried on Linux as far as that goes. The next Mac session has to confirm it.
- **Analysed:** the maker's macOS builds for both kinds of Mac were read on Linux (libraries, oldest macOS, signatures, commands they call) and compared with the whole list of what recovery
  has, taken from it on 25 December: 927 library files and 504 commands. The test script passed with a Linux copy of the same tool, sometimes an older version. That shows the test is right, not that the Mac build runs.

## Command-line tools

| Tool | Version | Added to the base | Size on disk, Intel / ARM | Needs macOS | State | What fails or is open |
|---|---|---|---|---|---|---|
| Node.js, npm | 26.15.1 | nothing but the tool, once our agent gives commands a security session (written, passes); on releases up to 0.0.11 the layer keeps programs from setting their title, which npm does first and which ends node there | 236 / 233 MB | 13.5 | **in the VM, 9 of 9** | npm packages with C++ parts need the `cc` layer and `python` |
| Python, uv | 3.14.11, 0.14.0 | nothing but the tool (standalone build) | 115 / 98 MB | 10.15 / 11 | **in the VM, 14 of 14** | uv asks Apple's certificate service (`trustd`), which isn't there, so the layer's `SSL_CERT_FILE` points it to the certificates that curl uses. `curses.panel` (`libpanel` missing); tkinter needs windows; `uvm push` refuses `ctypes/macholib/dyld.py` because of its name |
| Go | 1.27.5 | two settings (`SSL_CERT_FILE`, `GODEBUG`), so that it checks servers itself; `cc` for cgo | 265 / 255 MB | 13 | **in the VM, 9 of 9** with `cc` | programs built with a Go older than 1.27 ask Apple's `trustd` about servers; they need the certificate services as a layer, which works (session 3) |
| Rust, Cargo | 1.101.0 | `cc` as its linker | 530 / 454 MB | 13.1 to 14 | **in the VM, 9 of 9** with `cc` | without `cc`: `cargo check` and Clippy only |
| Java (Temurin) | 25.0.5.1 | for drawing a stand-in for the missing `JavaRuntimeSupport`, whose text part is ours, written with CoreText (`java/own`) | 195 / 254 MB | 11 | **in the VM, 8 of 8** | sound (`CoreMIDI` missing); windows |
| Git, Git LFS | 2.56.1, 3.8.1 | a self-contained build of Git (GitHub Desktop's); recovery has none | 116 MB, 120 on ARM | 13 | **in the VM, 12 of 12** | no keychain helper |
| CMake, Ninja | 4.5.2, 1.13.2 | nothing but the tool | 145 MB, both in one | 11 | **in the VM, 10 of 10** with `cc` | compiling needs `cc`; Xcode projects need Xcode |
| Ruby | 3.4.13 | `basics` (`install`, `libffi`), `cc` for gems with C parts; Ruby's own static library made readable for zig's linker | 71 / 66 MB | 15 / 14 | **in the VM, 11 of 11** with `cc` | nothing found |
| CocoaPods | 1.17.0 | Ruby, 48 gems of which 3 are compiled during the build with `cc` and `basics`, `git` | 108 MB with Ruby | 15 / 14 | **in the VM, 5 of 5** | building the app needs Xcode |
| fastlane | 2.243.0 | Ruby, 107 gems of which 7 are compiled during the build; `basics` for a stand-in of `xcode-select`, which it asks before each lane | 170 MB with Ruby | 15 / 14 | **in the VM, 5 of 5** | notifications (`UserNotifications` missing); its script for signing an app again calls `openssl`, which recovery lacks; building, signing and TestFlight need Xcode |
| MacPorts | 2.12.7 | `basics` for `bzip2`, without which it takes no ready-made package; a real `/opt/local` in the VM's memory | 32 MB, and 138 s for its list of ports | one build per macOS | **in the VM, 6 of 6** | it installs and runs `jq`. Compiling ports needs `cc` or `clt` |
| VS Code's command line | 1.151.1 | stand-ins for 16 frameworks; the services `keychain` to install extensions, whose signatures it checks | 1,488 MB | 15 | **in the VM, 4 of 4**; 3 without the services | the editor needs a window |
| Zed | 1.33.0 | stand-ins for 4 frameworks; `ZED_ALLOW_ROOT=true`, as it refuses root | 234 / 201 MB | 12 | **in the VM, 2 of 2:** version and help | the editor needs a window |
| Homebrew | 7.0.22 | its own Ruby 4.0.10, `git`, `basics` with `libffi`, `cc` on Intel, a writable `/usr/local` | 67 MB | 11 | **in the VM, 9 of 9** | it installs, runs and removes packages (`jq`, `xcbeautify`). It runs as root thanks to `/var/run/.dockerenv`. On Intel it installs nothing without a compiler in Apple's place (`homebrew-setup` puts `cc` or `clt` there), and has 2,514 of its 8,803 packages complete, not Node, Git, Python or CMake; on ARM 8,618. `uvm push` refuses `dyld.rb` because of its name |

**What can't work without a full macOS:** nothing among these tools so far. What is missing are 23 libraries for cameras, sound, printing and AI, for which stand-ins do as long as nobody uses them. A program that does use them, and Swift or
Apple's own headers, need files that recovery lacks: from Apple's Command Line Tools (`clt`), from Xcode, or a base made of your Mac's own macOS (`from: host`), which hasn't been tried with these layers.

Two layers of our own fill what recovery lacks for nearly all of them:

| Layer | What it adds | Size | State |
|---|---|---|---|
| `basics` | gzip, bzip2, xz, zstd, zip, make, rsync, du, sha256sum and its family, compiled from source; `shasum` and `sudo` as short scripts; diff, cmp, patch, base64, readlink, realpath, install, timeout, tac; the library `libffi`, for Ruby and Homebrew; a stand-in for `xcode-select` | 5 MB, 4 on ARM | **in the VM, 21 of 21** |
| `cc` | a C and C++ compiler without Apple's SDK: zig 0.17.1's clang with its own headers, and `cc`, `clang`, `ar`, `strip`, `xcrun` as Rust, Go, CMake and RubyGems call them | 359 MB with the C++ library, built once | **in the VM, 15 of 15:** C, C++, libraries, and a program that uses CoreFoundation; it refuses functions that exist nowhere, which configure scripts rely on. Rust, cgo and CMake work with it in the VM; needs macOS 15 |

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
where every function returns nothing. They carry the kind of signature that Apple's linker makes; without any, a hardened program such as Chrome refuses them. With it Chrome runs as Google made it.

What browsers need besides, found in sessions 4 and 5:

| What | Who needs it | Where it comes from |
|---|---|---|
| `kern.osproductversion`, the version number that only process 1 may set | Chromium, Chrome | our process 1, no cost worth measuring |
| a security session | Firefox, WebKit, Node | our agent, one system call |
| Apple's `launchd` and the services `apps`: `launchservicesd`, `coreservicesd`, `lsd`, `distnoted`, `notifyd`, `cfprefsd`, `trustd`, `securityd`, `dirhelper` | all of them | a layer that each Mac makes from its own recovery image (`services: [apps]`) |

| Browser | On disk, Intel | Without `apps` | With `apps` |
|---|---|---|---|
| Playwright's Chromium | 902 MB for all three | ends: nobody to register its message port with | **passes:** opens a page, clicks, takes a picture, in 18 s at its first start |
| Playwright's Firefox | | ends: no register of running apps | **passes**, 23 s |
| Playwright's WebKit | | ends, the same | starts, then waits for an app's first event. Recovery has the program that brings it, `appleeventsd`, and no job for it. Written: the job in `apps`; not tried yet |
| Google Chrome | 772 MB | says its version | **2 of 4:** runs a page's script and prints the page; it ends itself while it closes its window, and now and then before the picture is written |
| Firefox | 542 MB | says its version | the kernel ends it after about a second, for a use of message ports that it forbids to hardened programs. Likely its crash reporter, which Playwright's build leaves out. Not tried yet: without it |

The services start in 2 to 3 s, once per VM, and their layer is 40 KB: it holds job files only, the programs are recovery's own.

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

Their recipes make layers in the VM; what works there is in the tables above.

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

The open source and research behind these layers is in [credits.md](credits.md#what-helped-with-the-tools).

## What the Mac session has to show

One Intel Mac at a time, one VM at a time, in sessions of up to 45 minutes (`layers/mac/live/`, started by `.github/workflows/tools-mac.yml`):

1. Done in sessions 1 and 2: the list of recovery's commands and libraries, and the layers and tests above.
2. Done in session 3: with Apple's certificate services as a layer (the control channel stream's recipe `runner`: `trustd`, `securityd`, `dirhelper`), uv and Go work with no setting at all, and the switch to launchd in a running VM works.
3. Session 4, first Mac, done: Homebrew, Node, Go and Ruby pass every check. Recovery has 83 MB of fonts, 130 families, and draws text in the VM without Apple's font service. Then the Mac was lost; the next goes on with Java's text, CocoaPods and fastlane.
4. Session 4, done: Java draws text. The causes of the browsers' ends, by a small library that says where a program ended itself (`mac/probe/trace.c`).
5. Session 5, done: CocoaPods, MacPorts, VS Code's command line, Chromium and Chrome.
6. Session 6, done: fastlane, Zed's command, the browsers' whole tests with `apps`.
7. Next, scripts 073 on: WebKit with `appleeventsd`, WebKit and Chrome beside a window server; then Firefox without its crash reporter.
8. `uvm build` with the published PKG makes the same Node layer, and what a program that uses the processor's `vmcall` instruction does to the VM.

## What would make recipes simpler in `uvm`

- A `fetch` step with address and SHA-256, done on the host. Today `layers/tools/fetch.sh` has to run before `uvm build`.
- `env` and links in `uvm-layer.json`. Today a layer's settings are in an `env.sh` that the user has to source.
- Other layers attached while one is built, so that CocoaPods and fastlane needn't carry a compiler along and drop it again.
- A writable `/usr/local`, for Homebrew on Intel. Bases with `uvm-init writable` (KVM stream, 040f874e) have it: one call makes the folder writable and costs nothing before. On older ones `layers/homebrew/setup.sh` copies what is there to the work disk, mounts a 32 MB file system
  in memory over `/usr/local` (`mount_tmpfs -s 33554432 /usr/local`), copies the old content back, and links `bin`, `etc`, `include`, `lib`, `opt`, `sbin`, `share`, `var`, `Cellar`, `Caskroom` and `Frameworks` to
  folders on the work disk. The mount and the links worked in session 2. As a setting of the image, process 1 could do the same before the first command, with the folder's disk named in `uvm.yaml`.
- `uvm push` refuses every path with "dyld" in it. Python and Homebrew each have a harmless file with that name.
