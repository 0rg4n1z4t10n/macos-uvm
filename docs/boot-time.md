# Cold boot in about 3 seconds: research and options

Requirement (the owner, 2026-12-23): a VM must cold boot in about 3 s from a purpose-built minimal base image. Restoring a
saved machine state is not acceptable, and neither is a stock macOS image full of UI and apps. This page replaces the
saved-state plan in [fast-start.md](fast-start.md).

Research date: 2026-12-23. **[V]** = read in the cited source. **[I]** = our inference.

**Decision (the owner, 2026-12-23): option 1, trimmed real macOS.**

## Bottom line

- No public source shows real macOS (Apple's userland, so Xcode can run) cold-booting in ~3 s under
  Virtualization.framework. The best measured stock guest reaches SSH in about 11 s.
- Sub-second Darwin boots exist, but only without Apple's userland (no Xcode), or by replacing Apple's boot chain
  altogether (research projects, licence and maintenance problems).
- The realistic path to "a few seconds" with Xcode is a **trimmed real macOS guest with no GUI session**, which we
  estimate at 4-7 s, with ~3 s possible only in the best case. It has to be measured on the owner's Mac before anyone
  can promise a number.

## Measured numbers

| What | Time | Source |
|---|---|---|
| Stock macOS 27.2 guest (Tart, M4, idle host, 4 CPU, ~8 GB) to SSH | median 11.16 s (10.79-11.60) | [V] computingforgeeks xnulinux test |
| Same kind of guest on a loaded EC2 Mac until `tart exec` answers | 29.9-32.8 s | [V] computingforgeeks Tart benchmark |
| Tart in CI (Apple forum) | ~20 s alone, ~30 s with a second VM | [V] Apple forum 830124 |
| Tart clone + run | ~15 s, >45 s with a cold page cache on first launch | [V] openai/tart issue 903 |
| Stock VZ macOS VM to desktop with auto-login | 49 s | [V] xnulinux README |
| VZ host side: VM service up, then pre-boot | 0.3-0.5 s, then pre-boot within 2-3 s | [V] Eclectic Light 2023-10-21 |
| Guest kernel's first log line | 0.58 s after boot start (2022 guest) | [V] Eclectic Light 2022-07-12 |
| macOS 27 userland, no WindowServer, 8 daemons off, booted by xnulinux (no iBoot) | SSH 6.62 s median, of which a fixed 5 s sleep in the script; launchd 0.7 s after disk attach | [V] computingforgeeks xnulinux test |
| KidoDarwin (open-source XNU + launchd, ~30 MB, booted directly by VZ like a Linux kernel) | "around a second"; `kido run` of one command under a second | [V] kido-sh/kido README |
| vphone-cli's own Hypervisor.framework monitor booting Apple's cloudOS (PCC) restore ramdisk | firmware 52-300 ms, launchd 209-610 ms, first frame 2.3-3.7 s | [V] vphone-cli Research/Host benchmark |
| Bare-metal Mac (M4 Pro) for comparison | firmware ≥5 s, kernel ~4 s, loginwindow 10-15 s | [V] Eclectic Light 2025-08-29 |

No CI vendor publishes a cold-boot time. CircleCI says "usually less than 30 seconds" by keeping a pool of
pre-booted VMs; MacStadium Orka deploys a cached image in ~5 s on Apple Silicon (no suspend there); Namespace,
Blacksmith, WarpBuild, Depot, Buildkite, Bitrise and GitHub publish no number [V, vendor pages listed below].

**Where the time goes [I, supported by the numbers above]:** VZ start, AVPBooter, iBoot and the kernel take about
2-3 s. The rest of a stock boot (8-25 s) is userland: launchd starting a few hundred jobs, WindowServer, loginwindow,
the auto-login GUI session, Spotlight and friends. That is the part we can cut.

## Hard limits on the supported path

- `VZMacOSBootLoader` has no kernel, ramdisk or boot-args options and must use Apple's AVPBooter → iBoot →
  kernelcache chain [V, Apple docs].
- **Custom kernel collections: possible on newer guests, unproven on current ones** (corrected 2026-12-24). Guests up to
  macOS 14.3 refuse them. From 14.4 people report booting them through the guest's recovery, up to about 15.x; nobody has
  confirmed macOS 26 or 27, or an M4 or M5 host [V]. Third-party auxiliary kexts are still not supported in macOS VMs, and
  Apple says it has no plans to change that [V, UTM issue 4026]. See
  [apple-silicon/custom-kernels.md](apple-silicon/custom-kernels.md).
- **A graphics device is mandatory.** A macOS guest with no graphics device doesn't get past early startup [V, GhostVM
  issue 273]. "Headless" means no window, not no display.
- **Trimming launchd needs SIP off in the guest.** With SIP on, launchd ignores `launchctl disable` for Apple's
  services at every boot; only 2 of 273 labels stay off [V, binary-person/mac-os-debloat]. SIP can be turned off from
  the guest's recoveryOS [V, Eclectic Light; Tart FAQ]. Deleting files from the sealed system volume would also need
  authenticated-root off; whether a VZ guest boots such a modified volume is unverified [I].
- **The dyld shared cache comes from the OS cryptex**, grafted during early boot, so a stripped system volume still
  carries that work [V, Eclectic Light 2023-04].
- **Two macOS VMs per Mac** still applies.

## What Xcode jobs need from the guest

- **Builds and signing need no GUI session** [V, Apple testing guide; DTS]. They do need launchd, logd, notifyd,
  cfprefsd, opendirectoryd, configd, mDNSResponder, securityd, trustd, amfid, syspolicyd, filecoordinationd,
  diskarbitrationd and LaunchServices [V for trustd and filecoordinationd, rund issue 16 and Darling; rest I]. Signing
  needs an unlocked keychain (`security unlock-keychain`, `set-key-partition-list`), never as root [V, DTS forum 712005].
- **Simulator tests need a logged-in Aqua session** (WindowServer, loginwindow, auto-login), plus CoreSimulatorService,
  simdiskimaged, cryptexd and MobileAsset [V, Apple testing guide; forum 830152].
- **UI tests** also need that session unlocked and in the foreground, automation mode enabled
  (`automationmodetool enable-automationmode-without-authentication`) and TCC grants [V, DTS 840965, 793307;
  runner-images scripts].
- The GitHub runner is a per-user LaunchAgent with `SessionCreate` and `ProcessType=Interactive` [V, actions/runner
  templates]; .NET crypto goes through the keychain and trustd [V, Microsoft docs].
- No source shows Xcode working on recoveryOS/BaseSystem, in a chroot container, or on Darling [V: rund issue 16,
  Darling report]. A minimal image has to keep the full sealed macOS system and trim what runs, not what exists.

## Runner image constraints (from the runner work)

The build flavour must keep: launchd running LaunchDaemons (`uvm-agent` on vsock, and the job launcher), `/bin/bash`,
`su`, `stat`, `defaults`, `mount_virtiofs`, `shutdown`, optionally `sntp`; outbound HTTPS with working DNS and the system
root certificates (github.com, `*.actions.githubusercontent.com`); and the runner user's home with a login shell.
Option 1 keeps all of these, because it trims what runs, not what is installed. Options 2 and 3 would need each item
checked.

Without a GUI session, jobs run in a plain login shell. That is fine for builds and, contrary to a common assumption,
for keychain-based signing too: Apple DTS says signing works over SSH once the job runs `security unlock-keychain` and
`security set-key-partition-list -S apple: …` on a keychain holding both certificate and key, and does not sign as root
(forum 712005). Only Simulator and UI tests need the desktop flavour.

## Options, ranked

### 1. Trimmed real macOS guest, two flavours (chosen)

Supported Virtualization.framework, Apple's signed boot chain, Apple's userland, Xcode works.

- **Build flavour (target 3-5 s, estimate 4-7 s):** SIP off in the guest; no auto-login, so no WindowServer session
  beyond the mandatory display; launchd trimmed to the build service set above (Spotlight, Siri, iCloud, analytics,
  photo/media analysis, software update, Time Machine, notification centre, printing, screen sharing, apsd and the
  rest off); `uvm-agent` as an early LaunchDaemon on vsock, so readiness doesn't wait for network or login; the runner
  started by the agent in a fresh session for the job. Small memory (fewer pages to set up), base image kept warm in
  the host page cache, host process QoS raised.
- **Desktop flavour (Simulator and UI tests):** same image with auto-login and a minimal Aqua session. Expect ~8-12 s
  until measured otherwise; this is where the GUI cost is unavoidable.
- Risks: SIP off is a deliberate weakening inside a disposable VM (acceptable for single-use runners [I]); trimming
  must be revalidated on every macOS release; nobody has published a measured boot for such a guest yet.
- Building the image: install from IPSW (macOS 27 guest provisioning), boot the guest into recoveryOS once to run
  `csrutil disable` (needs automating: VNC keystrokes or a recovery script), then apply the launchd overrides and
  CI settings with `uvm.yaml` steps. Record a boot timeline (VZ start → kernel → launchd → agent hello) on every boot
  so regressions show up.

### 2. KidoDarwin-style micro-VM for jobs that need no Apple binaries

Open-source XNU + launchd booted directly by VZ, ~1 s, ~30 MB image, OCI push/pull, Docker-like CLI, Apache-2.0
[V, kido-sh/kido]. It is very close to the owner's original "container" idea, but Apple's own binaries don't run, so no
Xcode, no Apple clang, no codesign, no Simulator [V]. Useful only as a second runner type for portable command-line
jobs. Worth borrowing ideas from (direct kernel boot, image format, agent channel) rather than shipping as our runner.

### 3. Direct kernel boot of Apple's macOS userland (R&D only)

The xnulinux precedent boots a stock macOS 27 disk from a source-built XNU without iBoot (inside Linux), with the OS
cryptex merged into the system volume, AMFI patched and SIP relaxed; trimmed and headless it reached SSH ~1.6 s after
its fixed 5 s sleep [V]. vphone-cli shows a Hypervisor.framework monitor with only the public entitlement loading
Apple kernels directly in ~2-4 s to first frame [V]. Combining these could plausibly get Xcode-capable macOS under 3 s,
but: months of work, device and SEP/keystore emulation, AMFI and code-signing behaviour differ from real macOS, breaks
on every update, and running macOS outside Apple's boot path sits badly with the macOS and Xcode licences [I]. Not
recommended for this project unless the owner wants a research spike with a go/no-go gate.

### Not possible

- A ~3 s cold boot of a stock macOS image with a GUI session.
- Third-party boot kexts in VZ macOS guests, and custom kernel collections in guests older than macOS 14.4.
- A macOS guest without a graphics device.
- Booting real macOS through VZ without AVPBooter/iBoot (the PCC research VM's custom ROM path needs Apple-private
  entitlements and a research-only licence [V, apple/security-pcc]).
- More than two macOS VMs per Mac.

## Complement that isn't saved state: boot ahead

CircleCI's approach: keep a VM that was cold-booted for the next job, never used, and hand it the job when it arrives
[V, CircleCI]. Nothing is saved or restored, so it may fit the owner's rule; it hides whatever boot time remains. With two
VMs per Mac, one running job leaves room for one spare. This is the owner's call.

## Builds in a few seconds without saved state

- **Step cache** (Docker-like, keyed by parent image digest + step digest): unchanged steps cost nothing.
- **Changed step:** clone the parent disk (milliseconds), cold boot the build flavour (target 3-5 s), run the step, then
  `sync` and stop the VM without a full shutdown (APFS in the guest is crash-safe; to verify), clone the disk as the
  new cached layer. Overhead ≈ one boot plus a second or two, on top of the step itself.
- Slow steps (Xcode install) remain slow on a cache miss; push remains proportional to changed data (see
  [fast-start.md](fast-start.md)).

## Measure first on the owner's Mac

1. Stock guest: `log show --boot` timeline from VZ start to agent hello.
2. Same guest with SIP off and the build service set only, no auto-login.
3. Effect of memory size, CPU count, page cache (first vs second boot), and a second VM running.
4. Desktop flavour with auto-login: time to an Aqua session that runs `xcrun simctl boot`.
5. `sync` + hard stop versus clean shutdown for build steps.

## Sources

- computingforgeeks, xnulinux tested: https://computingforgeeks.com/xnulinux-run-macos-27-on-linux-on-apple-silicon-tested/
- computingforgeeks, Tart and others benchmarked: https://computingforgeeks.com/parallels-vs-utm-vs-vmware-fusion/
- Apple forum, VM boot time: https://developer.apple.com/forums/thread/830124
- Tart issue 903: https://github.com/openai/tart/issues/903
- AFK-surf/xnulinux: https://github.com/AFK-surf/xnulinux
- kido-sh/kido: https://github.com/kido-sh/kido and KidoDarwin: https://github.com/kido-sh/darwin
- Lakr233/vphone-cli: https://github.com/Lakr233/vphone-cli
- Eclectic Light: https://eclecticlight.co/2023/10/21/what-happens-when-you-run-a-macos-vm-on-apple-silicon/ , https://eclecticlight.co/2022/07/12/virtualisation-on-apple-silicon-macs-3-configuration-vm-and-boot/ , https://eclecticlight.co/2025/08/29/what-happens-during-startup/ , https://eclecticlight.co/2023/04/05/how-cryptexes-are-changing-macos-ventura/
- Apple, VZMacOSBootLoader: https://developer.apple.com/documentation/virtualization/vzmacosbootloader.md
- khronokernel, Apple Silicon VMs and kernel collections: https://khronokernel.com/macos/2023/08/18/AS-VM-SERIAL.html
- UTM issue 4026: https://github.com/utmapp/UTM/issues/4026
- binary-person/mac-os-debloat: https://github.com/binary-person/mac-os-debloat
- Apple security-pcc (VRE): https://github.com/apple/security-pcc and https://security.apple.com/blog/pcc-security-research/
- Apple testing guide (automation, Aqua session): https://developer.apple.com/library/tvos/documentation/DeveloperTools/Conceptual/testing_with_xcode/chapters/08-automation.html
- Apple forums: 712005 (signing over SSH), 840965 (UI tests and locked sessions), 793307 (automation mode), 830152 (simulator runtimes): https://developer.apple.com/forums/thread/712005
- darwin-containers/rund issue 16: https://github.com/darwin-containers/rund/issues/16
- actions/runner LaunchAgent template: https://raw.githubusercontent.com/actions/runner/main/src/Misc/layoutbin/actions.runner.plist.template
- actions/runner-images macOS scripts: https://github.com/actions/runner-images/tree/main/images/macos/scripts/build
- cirruslabs/macos-image-templates: https://github.com/cirruslabs/macos-image-templates
- CircleCI pre-booted macOS VMs: https://support.circleci.com/en/articles/15091283
- MacStadium Orka on Apple silicon: https://docs.macstadium.com/orka/orka-resources/apple-silicon-based-support
- Namespace: https://namespace.so/blog/mac-at-any-scale , Blacksmith: https://blacksmith.sh/blog/how-we-shipped-mac-runners-in-3-weeks , WarpBuild: https://warpbuild.com/blog/macos-runners
