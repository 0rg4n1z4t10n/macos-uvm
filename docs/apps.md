# Developer tools and apps on the recovery base

What each tool needs on top of the smallest macOS we have: Apple's recovery system, 15.8.3 (24H241), started without Apple's services. One recipe per
tool in [layers/](../layers/README.md). 25 December 2026.

The table's State says how far each one is:

- **In the VM:** the recipe made its layer in the VM on one of GitHub's Intel Macs and its test script ran there, so many checks passed. Last run: session 3, 51778248213, whose logs are on `vmm-logs/51778248213-tools`; what isn't in it is from session 2, 51754281384.
- **Fix written:** the cause is taken from the log or the tool's source and the fix is tried on Linux as far as that goes. The next Mac session has to confirm it.
- **Analysed:** the maker's macOS builds for both kinds of Mac were read on Linux (libraries, oldest macOS, signatures, commands they call) and compared with the whole list of what recovery
  has, taken from it on 25 December: 927 library files and 504 commands. The test script passed with a Linux copy of the same tool, sometimes an older version. That shows the test is right, not that the Mac build runs.

## Command-line tools

| Tool | Version | Added to the base | Size on disk, Intel / ARM | Needs macOS | State | What fails or is open |
|---|---|---|---|---|---|---|
| Node.js, npm | 26.15.1 | nothing but the tool | 236 / 233 MB | 13.5 | **in the VM, 6 of 9** (session 2) | node itself works, https too. Every npm command ends with an abort: npm first sets the process's title, and that ends node here. In session 3 our own workaround set the title once at its start, so everything but `--version` failed, which confirms the cause. Fix written: the title is deleted first and becomes a plain value. npm packages with C++ parts need the `cc` layer and `python` |
| Python, uv | 3.14.11, 0.14.0 | nothing but the tool (standalone build) | 115 / 98 MB | 10.15 / 11 | **in the VM, 14 of 14** | uv asks Apple's certificate service (`trustd`), which isn't there, so the layer's `SSL_CERT_FILE` points it to the certificates that curl uses. `curses.panel` (`libpanel` missing); tkinter needs windows; `uvm push` refuses `ctypes/macholib/dyld.py` because of its name |
| Go | 1.27.5 | nothing but the tool | 265 / 255 MB | 13 | **in the VM, 8 of 9,** and all 9 with Apple's certificate services as a layer (`cc` for one of them) | Go asks `trustd` too. `go install` works with `SSL_CERT_FILE`, a program whose `go.mod` names a Go older than 1.27 ignored it. Fix written: `GODEBUG=x509sslcertoverrideplatform=1` in the layer. Programs built with an older Go need the service layer. cgo needs `cc` and works with it |
| Rust, Cargo | 1.101.0 | `cc` as its linker | 530 / 454 MB | 13.1 to 14 | **in the VM, 9 of 9** with `cc` | without `cc`: `cargo check` and Clippy only |
| Java (Temurin) | 25.0.5.1 | nothing but the tool; for drawing an empty stand-in for `JavaRuntimeSupport` | 195 / 254 MB | 11 | **in the VM, 7 of 8** | the stand-in loads, but the text drawn is empty: no fonts, or no font service. Being looked at. Sound (`CoreMIDI` missing); windows |
| Git, Git LFS | 2.56.1, 3.8.1 | a self-contained build of Git (GitHub Desktop's); recovery has none | 116 MB, 120 on ARM | 13 | **in the VM, 12 of 12** | no keychain helper |
| CMake, Ninja | 4.5.2, 1.13.2 | nothing but the tool | 145 MB, both in one | 11 | **in the VM, 10 of 10** with `cc` | compiling needs `cc`; Xcode projects need Xcode |
| Ruby | 3.4.13 | nothing but the tool (portable build); `cc` for gems with C parts | 71 / 66 MB | 15 / 14 | **in the VM, 9 of 10** | gems with C parts: `nkf` works; `bigdecimal` and others that try to link Ruby's own static library failed, as zig's linker stops at a debugger's entry in it. Seen and fixed on Linux (`tools/plain-symbols.pl`): seven gems compile for macOS there. `fiddle` needs `libffi`, which `basics` now brings |
| CocoaPods | 1.17.0 | Ruby, 48 gems of which 3 are compiled during the build, `git` | about 80 MB with Ruby | 15 / 14 | **not made in the VM yet**; test 5 of 5 on Linux | the build stopped at two of its gems, for the same linker fault; same fix. Building the app needs Xcode |
| fastlane | 2.243.0 | Ruby, 107 gems of which 7 are compiled during the build | about 145 MB with Ruby | 15 / 14 | **not made in the VM yet**; test 5 of 5 on Linux | the same, at five gems; same fix. Notifications (`UserNotifications` missing); its script for signing an app again calls `openssl`, which recovery lacks; building, signing and TestFlight need Xcode |
| Homebrew | 7.0.22 | its own Ruby 4.0.10, `git`, `basics` with `libffi`, `cc` on Intel, a writable `/usr/local` | 67 MB | 11 | **in the VM, 3 of 9** | setup, version and list work: it runs as root thanks to `/var/run/.dockerenv` and finds our Git. No package has been installed yet: `brew install` reads as an unknown command, because its sandbox code loads `libffi`, which recovery lacks. Fix written: `libffi` 3.5.2 from source in `basics`. On Intel it installs nothing without a compiler in Apple's place (`homebrew-setup` puts `cc` or `clt` there), and has 2,514 of its 8,803 packages complete, not Node, Git, Python or CMake; on ARM 8,618. `uvm push` refuses `dyld.rb` because of its name |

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
- **A place for `/usr/local`:** it lies on the system disk, which is read-only and has no space left either: the first session failed there. Homebrew's Intel packages work nowhere else, so `homebrew-setup` asks `uvm-init writable /usr/local` (newer bases), and else puts a small file system in memory over it, with links to the work disk, which worked in sessions 2 and 3.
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

Nothing is published yet. Our reading of each licence, not legal advice:

| May be, with its licence text | May be, with the source code offered beside it | Not |
|---|---|---|
| Node, Python, uv, Go, Rust, Git LFS, CMake, Ninja, Ruby, CocoaPods, fastlane, Homebrew, MacPorts, Docker's client, Playwright and Chromium | Git, Java (Temurin), gzip, make, rsync, coreutils, Firefox, WebKit, Zed | Google Chrome, Visual Studio Code (Microsoft's build), Android Studio and SDK: their terms forbid passing them on. The recipe is published, the layer stays on the user's Mac |

`cc` stays unpublished until its headers are sorted: of 574 macOS headers that zig ships, 455 carry Apple's open source licence and 57 no open licence that we could find.

## What the Mac session has to show

One Intel Mac at a time, one VM at a time, in sessions of up to 45 minutes (`layers/mac/live/`, started by `.github/workflows/tools-mac.yml`):

1. Done in sessions 1 and 2: the list of recovery's commands and libraries, and the layers and tests above.
2. Done in session 3: with Apple's certificate services as a layer (the control channel stream's recipe `runner`: `trustd`, `securityd`, `dirhelper`), uv and Go work with no setting at all, and the switch to launchd in a running VM works.
3. Session 4: the fixes above, Homebrew installs a package, the gems of CocoaPods and fastlane compile, and which fonts and font services recovery has.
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
