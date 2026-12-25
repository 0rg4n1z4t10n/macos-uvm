# Process 1, launchd with almost nothing, and the control channel on arm64 macOS guests (2026-12-24)

**How read.** [V] = read in the cited source. Web pages came through WebFetch, which returns a model's extract, so re-read exact
lines before coding. **[V-log]** = our own Intel logs, read raw: `vmm-logs/51470727310-live` and `51446616445-live` (macOS 15.8.3
recovery, xnu-11417). [I] = inferred. [M] = from memory, no source read.
XNU = https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/ (stored copies, Oct-Nov 2026; tag not recorded).
[qemu-vmapple.md](qemu-vmapple.md) and [kernel-entry.md](kernel-entry.md) cover the direct boot ("own monitor") that several points below rely on.

## 0. Headlines
1. **[V-log] dyld, not launchd, does the cryptex step, for whatever program is process 1.** Both boots print the "Darwin Ignition
   Sequence" (libignition): "hello from launchd.1" and, with our script, "hello from bash.1".
   **With bash it failed**: "failed to lookup preboot: 1"; launchd mounted Preboot in the same step. [I] 1 = EPERM, launchd has an entitlement bash lacks.
   It did no harm there because recovery keeps its dyld cache on the system volume. **[I] On full macOS 13+ the cache is in the
   OS cryptex, so a script as process 1 would have no libSystem and the kernel would panic.** The Intel trick carries to recovery, not to full macOS as it is.
2. **[V] launchd has a built-in hook we could use without touching the system volume: boot task `rc.server`, program `/etc/rc.server`.**
   Keys: `PerformAfterUserspaceReboot`, `AllowCrash`. The file doesn't exist by default; needs root plus TCC or Full Disk Access to create.
   https://theevilbit.github.io/beyond/beyond_0034/ [I] `/etc` is on the Data volume, so SSV can stay sealed, and if the script never
   returns, launchd should never reach its daemons: "launchd with almost nothing" for one file. Untested.
3. **[V] A stock arm64 kernel tries to root BaseSystem first.** `bsdmgroot_bootable()` defaults to true under `__arm64__` and pivots to
   `arm64eBaseSystem.dmg` with macOS at `/System/Volumes/macOS`; boot-arg `-nobsdmgroot` turns it off (XNU bsd/kern/bsd_init.c;
   `config_basesystemroot` in config/MASTER.arm64.MacOSX). A 26.2 Mac's log shows Recovery and Base System mounted before launchd
   (https://eclecticlight.co/2026/02/03/what-happens-in-early-kernel-boot-on-apple-silicon/). [I] Possible free saving; purpose (FileVault unlock) and cost unknown.
4. **[V] With our own monitor, SIP, unsealed root, boot-args and the trust cache are all inputs we write**, no trip to recovery:
   `/chosen/asmb` `lp-sip0`, `lp-sip1`; `/chosen/memory-map` `TrustCache` (XNU kern_csr.c, kern_trustcache.c). [I] So our binary can be a platform
   binary through our own trust cache module, with AMFI left on.
5. **[V] The VMAPPLE kernel has no SPTM/TXM** (makedefs/MakeInc.def, `SPTM_ENABLED_SOCS_MacOSX` omits it; board_config.h has no `PMAP_CS`/`XNU_MONITOR`
   for it). [I] TXM is not in our way in a guest; plain AMFI is. No macOS 27 source tag, so 27 is unconfirmed.

## 1. Process 1
### How the kernel picks it
- [V] bsd_init.c: `bsd_utaskbootstrap()` clones with `CLONEPROC_INITPROC`, `bsdinit_task()` calls `load_init_program(p)`.
- [V-log] The RELEASE kernel prints "load_init_program: attempting to load /sbin/launchd". No other path is tried in our logs.
- **[M, not read]** kern_exec.c is cut off by the fetcher before `load_init_program`. From memory: `launchdsuffix` and the `/usr/appleinternal/sbin/launchd.*`
  paths are inside `#if DEVELOPMENT || DEBUG`; RELEASE has only `/sbin/launchd`. Check before relying on it.
- [V] `-s` sets `RB_SINGLE`; `rd=md0` roots from a RAM disk (bsd_init.c). Neither changes the program. [V-log] launchd argc 1, our script argc 2 (`#!`).
- [V-log] A `#!/bin/bash` script installed as /sbin/launchd works as process 1. [I] Same machine-independent code on arm64, and there the Mach-O that runs is
  Apple's own bash, already in the static trust cache.
### What code signing demands
- [V] Launch constraints sit in AMFI, one category per trust cache entry; category 1 needs parent `is-init-proc` (launchd). Pages read give no category for launchd itself.
  https://theevilbit.github.io/posts/launch_constraints_deep_dive , https://theapplewiki.com/wiki/Dev:Launch_Constraints
- [V] SIP "is required for launch constraints" (https://eclecticlight.co/2023/06/13/why-wont-a-system-app-or-command-tool-run-launch-constraints-and-trust-caches/). So SIP off should drop them [I].
- No kernel check that process 1 must be a platform binary was found; the relevant function was not readable.
- **[I] An ad hoc Mach-O outside every trust cache can't be process 1 with AMFI on:** such code is normally approved by `amfid`, which doesn't exist yet. Same for any
  own binary started while launchd is absent. Ways out: Apple's bash/perl only; a trust cache entry; or AMFI off.
- [V-log] launchd also has a boot task `allow-non-platform-code` ("allowing non-platform code now"). [I] With launchd replaced, nobody lifts that gate.
### What relaxes it on a release kernel
| Setting | Finding |
|---|---|
| `amfi_get_out_of_my_way=1` / `amfi=0x80` | [V] Works in arm64 guests: VZ guest after `bputil --disable-boot-args-restriction` and `nvram` (https://khronokernel.com/macos/2023/08/18/AS-VM-SERIAL.html); macOS 27 in xnulinux (docs/production.md). "Not allowed off on arm64" is wrong for guests |
| `cs_enforcement_disable` | [V] Read by non-`SECURE_KERNEL` builds, honoured only if `PE_i_can_has_debugger()` is non-zero, which is device tree `debug-enabled` (kern_cs.c, pexpert/arm/pe_init.c). [I] Not settable under VZ; settable in our own tree. Not needed |
| `-arm64e_preview_abi` | [V] Described as allowing non-Apple arm64e code (gist dariaphoebe/1a4428f7...). [I] Build our binaries plain arm64 and skip it |
| boot-args under VZ | [V] Apple lists `sip0`-`sip3` as changeable only from 1TR (Platform Security, LocalPolicy contents). [M] `sip2`/`sip3` are the kernel-CTRR and boot-args filters |
### Our own static trust cache
- [V] `load_static_trust_cache()` takes the block from `/chosen/memory-map` `TrustCache`: first module static, a second also static with `CONFIG_SECOND_STATIC_TRUST_CACHE`
  (`second_static_trust_cache` is in the arm64 macOS config), further ones only as engineering caches if allowed. A bad static module panics.
- [V] Under VZ, iBoot fills that block from Apple-signed images, so ours can't get in [I]. With our own monitor it can. Precedents: Ambrosia passes the block itself
  (docs/boot-process.md); ProjectMalum merges v1 caches into one v2 module so its ad hoc tool becomes a platform binary (https://github.com/geerlingguy/ProjectMalum/pull/1).
- [V] From userspace, loading needs `com.apple.private.pmap.load-trust-cache`, and static/engineering/legacy types are refused.

## 2. System volume
- [V] arm64 macOS enforces the seal: `FSIOC_KERNEL_ROOTAUTH`, else panic "rootvp not authenticated after mounting" (bsd_init.c).
  `CSR_ALLOW_UNAUTHENTICATED_ROOT` (0x800) is set only from `lp-sip1`.
- **[V] macOS 27 userland does boot from an unsealed volume, outside VZ:** xnulinux merges the OS cryptex into the system volume ("breaks the seal") and boots with
  `amfi_get_out_of_my_way=1 lp-sip0=0x802`; it says only "the unauthenticated-root bit" must stay long term.
  https://raw.githubusercontent.com/AFK-surf/xnulinux/main/docs/production.md . ProjectMalum: "SIP off, sealed-root checks off". Ambrosia's `CsrActiveConfig` documents 0x800.
- **Inside a VZ guest: no first-hand report found** for 14/15/26/27. [V] `csrutil disable` works in guests from recovery (12.x to 26.4; broken in a 26.5 beta, fixed in RC:
  https://developer.apple.com/forums/thread/824773). [I] `csrutil authenticated-root disable` uses the same policy path, so probably works. The kext gists use bless on the **host**, not the guest.
- [V] Usual recipe: `csrutil disable`, `csrutil authenticated-root disable`, mount the system volume elsewhere, edit, `bless --mount M --bootefi --create-snapshot`;
  undo with `--last-sealed-snapshot`. FileVault must be off [M].
- [V] Not possible under unpatched VZ: own kernel collections (`bputil`/`kmutil` can't reach the SEP). Published way round patches AVPBooter, iBoot stage 2 and the kernelcache
  (https://gist.github.com/steven-michaud/fda019a4ae2df3a9295409053a53a65c), with the AVPBooter part needing **host** SIP and SSV off. Not acceptable on the owner's Mac.
- **Offline editing:** [V] Data volume yes: vz-macos mounts it from the host and writes a LaunchDaemon, script and `.AppleSetupDone` before first boot (https://pkg.go.dev/github.com/tmc/vz-macos);
  plists must be root:wheel. [I] System volume can be edited offline too, but a host-made snapshot must be the one iBoot boots; with our own monitor we name the root ourselves.
- **Modified BaseSystem:** [V] with `CSR_ALLOW_ANY_RECOVERY_OS` in the SIP flags a RELEASE kernel sets `skip_signature_check` and will also try `arm64eBaseSystem.rooted.dmg` before the normal one
  (bsd_init.c, imageboot.c). **[I] This is the arm64 counterpart of our Intel recovery disk:** a changed BaseSystem from the kernel's own pivot, main volume left sealed. Untested.
- **launchd's job cache:** [V] `/System/Library/xpc/launchd.plist` has a signature, `launchd.plist.sig`, itself in the trust cache; iOS guests with an edited cache needed a loader patch or "Using unsecure cache"
  (https://github.com/Lakr233/vphone-cli/pull/807). [V-log] On Intel with SIP off our edited cache was accepted with the old `.sig` in place. [M] `launchd_unsecure_cache=1` is the boot-arg; no source read.
- **Minimal userland for a shell or runner [I + V-log]:** dyld, a dyld cache where dyld finds it, bash and tools, writable `/private/var`, `/private/tmp`, `/etc` (we used tmpfs plus `/System/Library/Templates/Data`).
  Own ad hoc binaries add `amfid` (or a trust cache); networking adds configd, name lookups mDNSResponder and opendirectoryd; Xcode adds the list in docs/boot-time.md.

## 3. Keeping launchd
- [V-log] Boot task order (15.8.3 recovery): exclaves-boot, fsck, mount-phase-1, data-protection, detect-installed-roots, select-boot-mode, commit-boot-mode, auto-pivot-root, allow-non-platform-code,
  restore-datapartition, mount-phase-2, enable-swap, sandbox-enable-root-translation, rc.cdrom, init-with-data-volume, deferred_install, fips, keystore-init, cache-start, dirs_cleaner, xpcroleaccountd,
  init_featureflags, EndpointSecurity, **rc.server**, ... then daemons. rc.server is skipped in recovery. Full arm64 macOS may differ.
- [V] The tasks are a plist inside the launchd binary (`__TEXT __config`, key `Boot`). Changing them means a changed launchd, so all of section 1 applies.
- [V] `rc.cdrom` has `PerformInBaseSystem` (our Intel early hook); [I] on arm64 it needs the modified BaseSystem above.
- **Earliest own code, no replaced process 1 [I]:** `/etc/rc.server` (before all daemons) > a LaunchDaemon with `RunAtLoad` (after every boot task).
- `launchctl disable`: [V] with SIP off all 273 loaded labels stayed off across reboots in a 26.5 VM; with SIP on, launchd drops the overrides at boot
  (https://raw.githubusercontent.com/OleksandrKrupko/mac-os-debloat/main/README.md). [V] WindowServer and loginwindow can be kept off this way, SIP off, AMFI on (https://raw.githubusercontent.com/emielvangoor/tpd/main/README.md).
- [V-log] boot-arg strings seen in launchd 15.8.3: `launchd_log_serial=`, `launchd_log_verbose_meta_limit=`, `launchd_verbose_coalition_logs=`. `launchd_missing_exec_no_panic` was not in our dump, which was a filtered one.
- **Published timings of trimmed arm64 boots: none new** beyond docs/boot-time.md (xnulinux: launchd 0.7 s after disk attach; SSH 6.62 s including a fixed 5 s sleep).
- [V-log] What launchd costs in our Intel recovery (nested VM, one boot each): load to shell 27.1 to 47.3 s = 20.2 s with launchd and only our job; 27.7 to 35.0 s = 7.3 s with our script as process 1.
  Serial logging inflates both. mount-phase-1 alone took about 6.9 s and restore-datapartition 5.6 s, the second being recovery-only work.

## 4. Control channel
- [V] XNU: `AF_VSOCK`, `SOCK_STREAM` only; `VMADDR_CID_HOST` 2; ports below 1024 need root; `socket()` returns ENODEV with no transport; a private protocol needs `com.apple.private.vsock` (bsd/sys/vsock.h, bsd/kern/vsock_domain.c).
- [V] The man page says "only stream connections from a guest are supported" (2020). Practice is ahead of it: vz-macos has the host connect to a guest agent on ports 1024/1025.
- [V] Apple DTS: on the host only `VZVirtioSocketDevice` makes connections; in a macOS guest the kernel provides the socket (https://developer.apple.com/forums/thread/731132).
- First macOS version: man page dated July 2020 and `VZVirtioSocketDevice` is macOS 11+ [V]; so [I] any arm64 guest (12+) has it. No Apple statement found.
- [V-log] The driver `AppleVirtIOSocket` (matches 0x00131af4) loads in Intel **recovery**, and Apple's perl can `listen` there. [I] arm64 recovery should match, since AppleVirtIO drives its disk too.
- [V-log] **Host-to-guest over vsock is not settled on Intel:** the guest listened at 57.4 s, but the host's first command hung until it was killed (the log's "answered 1526.0 s" is that kill), and the latency figures after it came with errors, so I don't use them.
  The VMM thread is on it (live 031, 035). qemu-vmapple.md has a working non-Apple vsock device (187/121 MB/s).
- [V] VZ trap: if the host leaves one host-initiated connection unread (8 KiB fills), a second `connect(toPort:)` stalls, 17.00 s in a test (https://github.com/joshuarli/ctrs/issues/25). Always drain.
- [V] Virtio console: macOS guests get `/dev/cu.virtio` and `/dev/tty.virtio` (https://raw.githubusercontent.com/s-u/macosvm/master/NEWS.md). PL011: the kernel's own console with `serial=3`; polled, slow per character (kernel-entry.md).
- **No published latency comparison for macOS guests was found.** Earliest to signal [I]:
  1. PL011: from kernel start, but kernel text only and it slows the boot. 2. vsock or virtio console: as soon as AppleVirtIO has matched, which is before the root disk mounts if that is virtio, so usable by the first process.
- [I] Recommendation: guest **connects out** to the host on vsock as its first act (one connect, no polling, matches Apple's documented direction), then carries exec and streams on it. PL011 for debugging only, off in timed boots.
- [I] With our own monitor, a store to a trapped address would signal even earlier, but only the kernel can do it.

## 5. Skipping Setup Assistant
- [V] macOS 27: `VZMacGuestProvisioningOptions` (`fullName`, `username`, `password`, `logsInAutomatically`, `enablesRemoteLogin`), set with `VZMacOSVirtualMachineStartOptions.setGuestProvisioning(_:)`. Guest must be 27+;
  read only "on the first boot after restore". https://developer.apple.com/documentation/virtualization/vzmacguestprovisioningoptions.md , https://developer.apple.com/videos/play/wwdc2026/224/
- [V] API is macOS 27.0+, **so the test Mac (host 26.7.2) can't use it**.
- [V] On any host: write `.AppleSetupDone`, account and LaunchDaemon into the Data volume offline (vz-macos). SIP off is still a recovery session under VZ; vz-macos automates it with `cove sip disable-auto`.
- [I] It is an image-build matter: it costs nothing at each boot. With no loginwindow, Setup Assistant never starts at all.

## 6. Signing the host tool (host SIP and AMFI on)
| Entitlement | Ad hoc | Note |
|---|---|---|
| `com.apple.security.virtualization` | yes [V] | "an ad hoc signature (`--sign -`) is enough" (https://lachlancox.dev/blog/2026-06-wwdc-virt-framework/) |
| `com.apple.security.hypervisor` | yes [I] | same unrestricted family; vz-macos signs itself with both [V] |
| `com.apple.vm.networking` | no [V] | "restricted to developers of virtualization software"; ask Apple, needs a provisioning profile. NAT needs nothing; running as root is the way round for vmnet |
| `com.apple.private.*` (e.g. `com.apple.private.hypervisor`) | no [V] | macOS kills a program claiming restricted entitlements with no profile (https://raw.githubusercontent.com/cioufong/vitrine/main/docs/signing.md). Needs AMFI off on the host |
- [I] For the PKG: Developer ID + hardened runtime + notarization, with the first two only. A plain helper can't carry a provisioning profile [V, vitrine], so anything restricted would need an app bundle.
- [V] vphone-cli runs with host SIP on using `csrutil enable --without debug` and `csrutil allow-research-guests enable`; that is a recovery change on the host, so not for us.

## 7. Carry-over from Intel
| Intel piece | arm64, Apple's VZ | arm64, own monitor (direct boot) | Blocker |
|---|---|---|---|
| SIP off through OpenCore `csr-active-config` | only via guest recovery, once per image | yes, `lp-sip0`/`lp-sip1` per boot | VZ: LocalPolicy |
| Boot-args per boot | stored in guest NVRAM, SIP/filter off first | yes, in boot_args | VZ: no API |
| Edited recovery (BaseSystem) disk | no, signature checked | probable, `CSR_ALLOW_ANY_RECOVERY_OS` | untested |
| Script as /sbin/launchd, recovery | no | probable | needs the row above |
| Script as /sbin/launchd, full macOS | needs unsealed volume, unproven | needs cryptex cache merged or a signed, entitled process 1 | ignition fails for bash |
| Own Mach-O as process 1 | AMFI off in guest | yes, own trust cache | VZ: iBoot owns the trust cache |
| `rc.cdrom` early start | no | with edited BaseSystem | seal |
| `/etc/rc.server` early start (new) | yes, probably | yes, probably | untested |
| Edited launchd job cache | needs unsealed volume | same, simpler | cache signature |
| `launchctl disable` with SIP off | yes | yes | none |
| Perl/bash vsock service | yes | yes, with a virtio-vsock device | drain rule; Intel host side not fixed |
| Kernel patches | no | yes, in guest memory | licence question, limits-and-licences.md |

## Open questions only a test on a Mac can answer
1. Does `/etc/rc.server` run on 26/27 arm64, at what time after kernel start, and do daemons stay unstarted if it never returns?
2. Which processes must exist for the runner if they do (then start chosen jobs with `launchctl`, or let the script return)?
3. Does a VZ guest on 26.x boot after `csrutil authenticated-root disable` plus a blessed snapshot?
4. Is the "failed to lookup preboot: 1" for bash an entitlement check, and does SIP off or AMFI off change it on arm64?
5. How much does `-nobsdmgroot` save, and does the boot still finish with FileVault off?
6. Does an edited `arm64eBaseSystem.dmg` or `.rooted.dmg` boot with `CSR_ALLOW_ANY_RECOVERY_OS` set?
7. Round trip and first-byte time of vsock, virtio console and PL011 on arm64.
8. Do launch constraints on bash or launchd bite when process 1 is replaced with SIP on?

## What this means for boot time
- On arm64 the likely big win is still not running launchd's daemons. `/etc/rc.server` gets most of that with a sealed system, Apple's launchd as process 1 and no patching. **Try it first**, under VZ, on an ordinary guest.
- Replacing process 1 saves launchd's own boot tasks on top. That is worth it only in the recovery-style image or after merging the cryptex, and only with our own monitor.
- `-nobsdmgroot` is a one-line test that might remove a second disk image mount from every boot.
- No number here is an arm64 measurement. The Intel saving (about 13 s) came from a nested VM with slow serial output and won't transfer one to one.

## Not read
- kern_exec.c `load_init_program` (past the fetcher's 120,000-character limit).
- theevilbit's "amfi_launch_constraints" and Eclectic Light 2026-04-29. GitHub pages limited on two tries: zyvor-fluxvm PR 241, kbf PR 1682, osmates PR 571. Limited on the one try I made: kbf PR 1688, kernova issues 132 and 686.
- hacktricks.wiki and chefkiss.dev refused the fetcher.
