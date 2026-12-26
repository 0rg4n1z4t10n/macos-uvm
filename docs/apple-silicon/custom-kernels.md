# custom or trimmed kernel / kernel collection (KC) in an arm64 macOS guest

Research date 2026-12-24. **[V]** = read in the cited source. **[I]** = inferred. Pages were read through WebFetch, which
returns extracts (some from stored copies weeks old), so quotes are short and code was not read line by line.
Nothing was run. Not read: blacktop's releases page and issue list, vphone-cli PR 613 "Stop writing boot-args the guest
never reads" (rate limit / robots), the Reddit thread "Booting a custom compiled kernelcache in VZ.fm" (blocked),
Apple's IPSW CDN (blocked here, so no kext count from a real file).

## 1. blacktop/darwin-xnu-build
https://github.com/blacktop/darwin-xnu-build (README.md, build.sh)

- [V] Compiles: every listed version, 12.5 to 26.5. No macOS 27 entry. Configs: T8101, T8103, T6000, VMAPPLE.
- [V] "Boots", arm64: ✅ only for 14.3, 14.4, 14.5, 15.0, 15.6. ❔ for everything else, **including all of 26.0 to 26.5**
  (26.0 is ✅ on x86_64 only). The column doesn't say which machine config was booted; 14.3 is the only version the README
  ties explicitly to "Virtualization.framework with MACHINE_CONFIG=VMAPPLE".
- [V] README: "Virtualization.framework guests need macOS 14.4 or newer to boot a custom kernel", citing issue #16.
  (This sits oddly with its own 14.3 VMAPPLE claim; issue #16 explains 14.3 needed extra patches.)
- [V] Steps: `MACOS_VERSION='26.5' KERNEL_CONFIG=DEVELOPMENT ARCH_CONFIG=ARM64 MACHINE_CONFIG=VMAPPLE ./build.sh --kc`;
  put `fakeroot/oss-xnu.macOS.26.5.kc.vmapple.development` on the guest's data volume; start in recovery
  (`tart run --recovery <vm>`); `csrutil disable`;
  `kmutil configure-boot -v "/Volumes/Macintosh HD" -c "/Volumes/Macintosh HD/Users/<you>/Desktop/<kc>"`; reboot; check
  `uname -v`. If configure-boot refuses, set Reduced Security in Startup Security Utility first. No `bputil` in the README.
- [V] build.sh `build_kc`, arm64: `kmutil create -v -V $KC_VARIANT -a arm64e -n boot -s none -B <out> -k <kernel>
  -x $(ipsw kernel kmutil inspect -x --filter "$KC_FILTER")`. Default `KC_FILTER` drops
  `com.apple.driver.SEPHibernation|ExclavesAudioKext|AppleH11ANEInterface|AppleFirmwareKit|AppleARMWatchdogTimer`
  **and every kext depending on them**. So KC_FILTER is already a kext-trimming knob.
  `--elide-identifier com.apple.ExclaveKextClient` is used only on x86_64.
- [V] A KDK matching the version is needed (12.5 21G72 ... 15.6 24G84, 26.0 25A353, 26.5 25F71; 26.1 and 26.3 map to beta KDKs).
  kmutil man: "As of macOS 13.0, a KDK is required to create a new boot or system kext collection"
  (https://keith.github.io/xcode-man-pages/kmutil.8.html).
- [V] Known failures: T8103 miscompiles for at least 14.3, try boot-arg `-unsafe_kernel_text`; and issue #22 below.
- No blog post by blacktop on this found. medfa12/xnu-hybrid4k (fork, xnu-12377.121.6 = 26.5) repeats the same VM steps and
  reports no boot of its own on 26 [V].

## 2. The conflict: who is right?

**Both, for different times and different hosts. Our docs are out of date.**

- [V] khronokernel, 2023-08-18: "it seems `bputil`/`kmutil` cannot communicate with the SEP to configure boot for custom Kernel
  Collections", including auxiliary KCs. Written in the macOS 13/14-beta era.
  https://khronokernel.com/macos/2023/08/18/AS-VM-SERIAL.html (the 2023-08-08 post's kmutil recipe is for the bare-metal *host*)
- [V] jprx, issue #16: "Virtualization.framework guests on 14.3 and older will not boot custom kernels without [some
  modifications]... Guests running 14.4 and on should allow you to boot custom kernels without these changes."
  https://github.com/blacktop/darwin-xnu-build/issues/16 . What Apple changed in 14.4 is not documented anywhere I found.
- [V] jade.fyi, 2025-05-11: UTM guest, KDK_15.4_24E248, `kernel.development.vmapple` from the KDK, KC built with
  `kmutil create`, then `csrutil disable`, `bputil --disable-boot-args-restriction`, `kmutil configure-boot`. They rebooted and
  found DTrace broken on it, then went back to "a production kernel". So it booted [I: no uname shown].
  https://jade.fyi/blog/misadventures-in-dtrace/
- [V] **Counter-evidence that matters to us: issue #22** ("Failure booting XNU on macOS 15.0 UTM VM on M2 host"). Same steps
  work on an M1 host but "fail on both a M2 and M3 MBA"; also reported on 15.1 and 15.5. The VM fails with no message.
  A KC repacked with the **KDK's own KASAN kernel booted on the M3 host**; the source-built one didn't. jprx blames the KDK's
  kernel support libraries on M2 and newer, and only tests on M1. No fix posted.
  https://github.com/blacktop/darwin-xnu-build/issues/22
- [V] steven-michaud's "Custom Boot Objects in Virtualization Framework macOS Guest VMs" still says the VM "always refuses" a
  custom KC unless AVPBooter, LLB and iBoot are patched, with 14.4 as the example. Undated text, contradicted by jprx and jade.
  https://gist.github.com/steven-michaud/16cff5628850799e428a2f2c56029677
- [V] **UTM issue 4026 is a different feature.** It's about third-party kexts (auxKC), and Apple's "isn't supported on macOS VMs"
  reply (FB17890643) is about auxKC only. The failure is `BOOTPOLICY_ERROR_ACM` from `_validate_acm_context` in the VM's SEP
  stand-in. JJTech0130 said in the same issue that "you can boot a patched kernelcache with `kmutil configure-boot`".
  https://github.com/utmapp/UTM/issues/4026
- [V] auxKC does work after patching AVPBooter (host SIP + authenticated-root off), LLB, iBoot and kernelcache: macOS 12-15, 26,
  and 27.0-27.2.1 confirmed Oct/Nov 2026. Needs the host's protection off: **not acceptable on the owner's Mac [I]**.
  https://gist.github.com/steven-michaud/fda019a4ae2df3a9295409053a53a65c , https://github.com/openzfsonosx/vz-kext-loader
- [V] Apple DTS (Kevin Elliott, Sep-Oct 2025, bare metal): no need to build XNU, the KDK already holds development kernels; versions
  must match exactly. Booted on M2 with 15.6. On newest hardware the *development* kernel panics or loops (M5 Pro 26.3.1, M6
  27.0.1) while a KC made with the KDK's *release* kernel boots.
  https://developer.apple.com/forums/thread/801605 , https://developer.apple.com/forums/thread/818035
- [V] The KDK README says Apple silicon doesn't support installing KDK kernels (quoted by jade); practice contradicts it.
- **Nobody has publicly confirmed a custom KC in a VZ guest on macOS 26 or 27, or on an M4/M5 host.** [I: from absence in all the above]

**Best bet for us [I]:** Apple's own `kernel.release.vmapple` from the matching KDK + a trimmed kext list. It avoids the
source-build failure on M2+, and release KCs are the ones that boot on new chips.

## 3. boot-args in a VZ guest

- [V] Apple: LocalPolicy `sip3` present and true means "iBoot won't enforce its built-in allow list for the boot-args NVRAM
  variable". Settable by `csrutil` or `bputil` from 1TR only. Without it, args are filtered by an unpublished allow list.
  https://support.apple.com/guide/security/secc745a0845/web ; Asahi: `sip3` = "boot-args filtering disabled"
  https://asahilinux.org/docs/fw/boot/
- [V] `bputil -a` / `--disable-boot-args-restriction` sets it; needs 1TR. https://keith.github.io/xcode-man-pages/bputil.1.html
- [I] So: Full/Reduced = filtered; Permissive alone (`-n`) = still filtered; `csrutil disable` or `bputil -a` = unfiltered.
- [V] From the running OS with SIP off: `sudo nvram boot-args="..."`.
- [V] From the host: private `VZMacAuxiliaryStorage` methods read, set and remove NVRAM variables with the VM off
  (`SetValueForNVRAMVariableNamedError`, `AllNVRAMVariablesWithError` ... in the Go bindings).
  https://pkg.go.dev/github.com/tmc/apple/private/virtualization . Guest policy still filters the value [I].
- **Weak spot:** I found no source showing a VZ macOS guest honouring a custom arg. jade "didn't get that piece to work", and a
  vphone-cli PR is titled "Stop writing boot-args the guest never reads" (iOS guest; body unread). Test before relying on it.

## 4. What trimming could gain

Size and count
- [V] macOS 12.0.1 VMAPPLE boot log: "655 kext personalities sent to the IOCatalogue; matching started." Includes hardware a VM never
  has: Broadcom and CSR Bluetooth USB, AppleSMC, AppleA7IOP, IOSlaveProcessor, FairPlayIOKit, AppleEffaceableStorage.
  https://gist.github.com/nick-botticelli/8f5eb526d4a899c906aae651a7318a40
- [V] A macOS 27 KC linked for xnulinux is `0x55a8000` bytes = 89.8 MB (https://computingforgeeks.com/?p=195857).
- [V] One bare-metal Mac shows 256 loaded kexts. No published count for vma2.
- Needed, from that log's load order [V] and my reading [I]: corecrypto, AppleEncryptedArchive, Libm, pthread, CoreTrust,
  AppleImage4, AMFI, AppleMatch, Sandbox, quarantine, AppleSystemPolicy, EndpointSecurity, CoreAnalyticsFamily, IOReportFamily,
  IOStorageFamily, APFS, AppleARMPlatform (with GIC/timer), IOCryptoAcceleratorFamily, IOPCIFamily, IONetworkingFamily,
  IOSerialFamily, IOHIDFamily, AppleVirtIO, AppleVirtIOStorage, AppleVirtualPlatform, AppleVPCredentialManager, AppleVPKeyStore,
  AppleFDEKeyStore, AppleDiskImages2 (cryptex), the paravirtual GPU (a guest needs a display).
- Candidates to drop [I]: Bluetooth, USB beyond what IOHID needs, SMC, A7IOP/RTBuddy, audio, ANE, FairPlay, Thunderbolt, camera,
  EffaceableStorage. Dependencies may drag some back.

Time
- [V] VZ guest 12.x: first kernel line 0.578 s, first virtio device 0.652 s, 4 cores up 0.652 s after boot start
  (https://eclecticlight.co/2022/07/12/virtualisation-on-apple-silicon-macs-3-configuration-vm-and-boot/).
- [V] VZ guest 27.2.1 (Tart, 2 CPU): loginwindow starts 3 s after `kern.boottime`, Dock at 49 s
  (https://braindetox.kr/posts/xnu_linux_kernel_module_macos_arm64.html; a write-up of xnulinux, not its README).
- [V] Bare metal M4 Pro, 26.2: kernel 5.30 s, APFS 6.130, launchd attempt 6.375 = **1.08 s kernel to launchd**, including SEP
  and hardware a VM lacks (https://eclecticlight.co/2026/02/03/what-happens-in-early-kernel-boot-on-apple-silicon).
- [V] xnulinux: PureDarwin (no Apple kexts) banner 2.0 s, launchd 3.2 s = ~1.2 s (https://kextcache.com/xnulinux/); macOS 27 disk
  attach to launchd 0.7 s.
- [V] No published kernel-to-launchd time for a VZ macOS guest, and no published gain from trimming kexts.
- [I] Kernel to launchd in a VZ guest is under 1 s, so trimming saves perhaps **0.1-0.4 s**, plus some tens of ms of iBoot
  loading/hashing a smaller KC. Userland is where the seconds are.

## 5. Doing it hands-free

- [V] `kmutil configure-boot` works only in Recovery; `coih` changes only in 1TR. `bputil` takes `-u USER -p PASSWORD`, so no prompt,
  but the downgrades need 1TR, "not when called from normal macOS". So a booted guest can't do it; one recovery boot is needed.
- [V] VZ's public `startUpFromMacOSRecovery` (macOS 13+) is accepted for `csrutil disable` in VMs (forum 709453, Tart, Lume).
- [V] Lume: `lume sip off <vm> --admin-user admin --admin-password-stdin` does it with three boots (normal, recovery with VNC keys +
  OCR, normal check). Verified for Tahoe only. `lume clone` keeps the state as disk and NVRAM travel together.
  https://cua.ai/docs/concepts/how-sip-works-in-lume-vms
- [V] cove (tmc/vz-macos): `cove sip disable-auto -user admin -password secret -confirm`, also attaches a `recovery-disk.img`.
- [V] Packer Tart builder: `recovery = true` + `boot_command` over VNC; 100 ms per key, 10 s default first wait.
- [V] Trap: 26.5 beta guests rejected the correct password for disabling SIP (FB22649912); one vendor says fixed in RC 25F71, a UTM user
  still failed on RC (https://developer.apple.com/forums/thread/824773).
- [V] `bputil` "rewrites the whole policy from the flags it is given": pass all flags at once, rerun `csrutil` after (vz-kext-loader).
- [I] Shortest recipe: put KC and script on the Data volume beforehand, then type one line in recovery Terminal:
  `bash "/Volumes/Macintosh HD/Users/Shared/k.sh"` running `bputil -nkcas -u .. -p ..`, `csrutil disable`, `kmutil configure-boot`.
  jaikiran ran such a script on bare metal [V]. Whether csrutil/kmutil prompts can be fed from a script is untested.
- Time: no source publishes it. [I] 1-3 min, **once per image build**; clones inherit it, so nothing is added per boot.

## Related: skipping Apple's firmware

- [V] **Ambrosia** (steelbrain, first release Nov 2026, GPL-2.0+/LGPL-3.0+): replaces AVPBooter **and iBoot** on QEMU `vmapple` under HVF.
  Guests 12.6, 13.6, 14.6.1, 15.6.1, 26.6.2, 27.0.1, 27.2.1, **with SIP on**. Its config bundle sets boot-args, adds kexts and patches
  KC entries, with no LocalPolicy or recovery step. SSH 10-25 s after QEMU start. No desktop alone; needs a patched QEMU; guest
  installed with VZ first. https://github.com/steelbrain/ambrosia
- [V] On KVM (M2 Max, 27.2.1) kernel entry came at 2.22 s
  (https://joshuawarren.com/blog/macos-27-gpu-vm-t3-code-omarchy-apple-silicon/).
- [I] It loads the guest's own KC, so a trimmed one should be possible there; its docs don't claim it.
- [V] `kmutil configure-boot --raw --entry-point --lowest-virtual-address` accepts any raw object, so iBoot could start our own code [I].
- [V] Warning for image choice: guests updated to 15.8.1 get `mBoot-20457.1.29` and only ~1.75 GB usable RAM
  (https://developer.apple.com/forums/thread/850891).

## Verdict

| Route | Works on | Evidence | Boot-time gain |
|---|---|---|---|
| KDK release/dev kernel + trimmed KC, `kmutil configure-boot`, stock VZ | guests 14.4+; shown around 15.x; 26/27 and M4/M5 hosts unconfirmed | medium (jade, issue #22 KASAN repack, jprx) | 0.1-0.4 s [I] |
| Source-built XNU VMAPPLE, same way | M1 hosts, 14.4-15.x; **fails on M2/M3 hosts** | medium, several users, no fix | same, plus whatever we remove from XNU |
| Custom KC on guests 14.3 or older | only with patched AVPBooter/LLB/iBoot | good | not worth it |
| Third-party kexts (auxKC) in VZ | 12-27.2.1 with patched boot chain, host SIP off | good (3 people) | none; don't |
| boot-args only (`csrutil disable` + nvram) | documented for Macs, unproven in VZ guests | weak for VMs | small, cheap to try first |
| Ambrosia-style firmware on our own VMM | 12.6-27.2.1 under HVF | good (README, third party on KVM) | up to the iBoot share; largest here [I] |

## Open questions only a test on a Mac can answer
1. Does a KC from `kernel.release.vmapple` boot in a 26.x/27.x VZ guest on an M5 Max? With all kexts first, then trimmed.
2. Does the guest honour custom boot-args after `csrutil disable` alone, or only after `bputil -a`? (`sysctl kern.bootargs`)
3. Kernel start to launchd in ms in a VZ guest, stock against trimmed.
4. Kext count and size of the guest's KC (`kmutil inspect -V release --no-header | wc -l`).
5. Does the custom policy survive a clone that gets a new machine identifier?
6. Do `csrutil disable` and `kmutil configure-boot` run from a script without prompts, and how long does that recovery pass take?

## What this means for boot time
A trimmed kernel collection is possible on current guests, but it's a small win (tenths of a second) with a real risk on M5. Do it
after userland trimming and firmware. The first tests to run are 2 and 3, which need no custom kernel. `docs/boot-time.md` lines 49-51 and 132 and
`docs/design.md` line 75 should be corrected: custom boot KCs are possible from guest 14.4; third-party auxiliary kexts are not.
