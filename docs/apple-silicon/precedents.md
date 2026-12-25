# Published projects that boot XNU on Apple silicon without the VZ macOS boot chain

Read 2026-12-24. **[V]** = read in the cited source. **[I]** = inferred. **[S]** = seen only in a secondary source.
WebFetch returns extracts made by a small model, not raw files: re-read constants in the source before coding from them.
Some GitHub pages were stored copies (Oct-Dec 2026). Timings are the authors' own unless said otherwise.

## Short comparison

| Project | What is proven to boot | Host needs | Licence | Time |
|---|---|---|---|---|
| **Ambrosia** (steelbrain) | **Apple's own macOS 12.6 to 27.2.1 kernels and userland**, SIP on in guest, no AVPBooter, no iBoot | patched QEMU on HVF, public entitlement | GPL-2.0-or-later OR LGPL-3.0-or-later | SSH 10-25 s after QEMU start, untrimmed guest |
| **vphone-hv** (Lakr233/vphone-cli) | Apple's cloudOS (PCC) 18.x-27.2.1 kernels + SPTM/TXM, iPadOS 27.0.1 userland | own monitor, **SIP on**, only `com.apple.security.hypervisor` | MIT | launchd 209-420 ms after start |
| **kido / KidoDarwin** | open XNU (26.5 source) + open userland, no Apple binaries | public `VZLinuxBootLoader`, only `com.apple.security.virtualization` | Apache-2.0 / APSL / BSD mix | "< 1 s" for boot + command + exit |
| **xnulinux** | source-built XNU + Apple's macOS 27.2.1 userland, inside a Linux VM | arm64 Linux with 4K pages | GPL-2.0 / APSL / BSD mix | SSH 6.62 s median (M4), third-party test |
| **UniXNU / macOS-DroidVM** | source-built XNU + Apple kexts from the kernelcache, macOS 27 on phones/crosvm | UEFI | BSD-2-Clause-Patent (UniXNU) | none published |
| QEMU `vmapple` + steelbrain gist | Apple's macOS 13.6-26.6.2 through AVPBooter + iBoot | HVF, public entitlement | GPL (QEMU) | none for boot alone |

None of these needs SIP or AMFI off on the host. Only vphone-cli's older `pv3` backend (VZ with private entitlements) did.

## 1. Ambrosia: the closest thing to what we want

Source: https://github.com/steelbrain/ambrosia (README, docs/machine.md, docs/boot-process.md,
docs/internals/replacing-iboot.md, docs/internals/handover.md, docs/configuration.md, docs/running.md). Rust, 23 commits
in the copy read.

**What is proven**
- **[V]** It replaces AVPBooter and iBoot: loaded with `-bios`, reads the installed disk, enters Apple's kernelcache. Tested
  under HVF with SIP on and no boot-args: 12.6, 13.6, 14.6.1, 15.6.1, 26.6.2, 27.0.1, 27.2.1.
- **[V]** HVF: "about 10 to 25 seconds" to SSH from QEMU's start. No per-stage times published.
- **[V]** Limits: can't install macOS or start recoveryOS (guest must first be installed with VZ); no Metal device, so
  WindowServer waits and no login session starts. Services and SSH work.
- **[V]** It has a "restore boot" path that starts a kernel collection with a RAM disk and trust cache.
- **[V]** 26.7.x isn't in the tested table; 26.6.2 is the nearest. The table doesn't name the host chip or macOS.

**What the booter must do (docs/internals/replacing-iboot.md)**
- **[V]** Entry state: EL1h, DAIF masked, MMU and caches off, `TCR_EL1`/`TTBR0_EL1`/`TTBR1_EL1`/`VBAR_EL1` = 0, FP on,
  x0 = physical address of boot_args, PC and x30 = entry, other registers 0.
- **[V]** boot_args revision 3, version 2. Command line cut to 607 bytes on 12.6/13.6 and 1024 later.
- **[V]** `virtBase - physBase` must be a multiple of 32 MiB; collection on a 16 KiB page in the first 32 MiB; slide
  32-512 MiB. Trust caches directly **below** the collection (26.6.2+ panics if above), device tree **above** it.
- **[V]** Example log: `physBase 0x100000000 virtBase 0xfffffe0020000000 top 0x1058b0000 memSize 0x1ffb38000 slide 0x19a6c000`,
  216 collection entries, 0x4dac000 bytes. Boot objects of 27.0.1: 412 disk requests, 27.5 MB.
- **[V]** Kernelcache is IM4P/LZFSE holding an arm64e `MH_FILESET`; the kernel applies its own chained fixups.
- **[V]** Files, from Preboot `/G/boot/H/` (H from `/G/boot/active`): `apticket.der`, `kernelcache`, `devicetree.img4`,
  `root_hash.img4`, `base_system_root_hash.img4`, `FUD/StaticTrustCache.img4`, `BaseSystemTrustCache.img4`; NVRAM from aux
  (region 2, 1 MiB at 0xA00000).
- **[V]** Device tree is the guest's own template. `/chosen`: `secure-boot`, `effective-security-mode-ap`,
  `effective-production-status-ap` = 1; `/chosen/asmb` carries LocalPolicy, and the kernel reads the SIP flags there.
- **[V]** Nodes removed: `gfx`, `iosurface-mapper`, `avp-ctrr` (kernel then skips CTRR lockdown), `/osenvironments`. Node kept:
  `avp-sealed-registers` (without it 27.0.1 never answers SSH). `DoNotUseSEP` isn't needed here, though the gist in section 5 needs it.
- **[V]** `CsrActiveConfig` sets SIP bits per boot without touching the disk (0x7f = off; 0x800 = unsealed root allowed).
  So the launchd trimming that needs SIP off no longer needs a recoveryOS trip **[I]**.
- **[V]** Our own kexts load from an in-memory Auxiliary KC with SIP on, unsigned. Developer mode is reported as forced on.

**Pointer authentication, the main HVF problem**
- **[V]** The kernel uses `hvc #0` with IDs 0xC1000000-0xC1000006. Public Hypervisor.framework answers
  0xC1000000-0xC10000FF itself, without an exit, and fails them. The private mode needs an Apple-only entitlement.
- **[V]** From macOS 14 the kernel spins on failure (`hvc #0` then `cbnz x0, .`). Fix: replace each `cbnz` with `nop`;
  19 sites in 14.6.1-27.2.1, none in 13.6.
- **[V]** The kernel never writes the PAC key registers itself, so the booter sets five keys (IA, IB, DA, DB, GA) on every CPU,
  secondaries included, or a guest "hangs as launchd starts". Cost: one key set shared by all processes.

**Machine the monitor must provide (docs/machine.md)**

| Device | Address |
|---|---|
| Config block (CPU count +0x04, ECID +0x18, RAM size +0x20, random +0x38, serial +0x500) | 0x00400000 |
| DMA doorbell, address hardcoded in macOS; must be absorbed | 0x004ffff8 |
| GICv3 distributor / redistributors / GICv2m MSI frame | 0x10000000 / 0x10010000 / 0x1fff0000 |
| PL011 UART / PL031 RTC / GPIO / pvpanic | 0x20010000 / 0x20050000 / 0x20060000 / 0x20070000 |
| Firmware disk interface (Ambrosia only) | 0x30000000 |
| AES engines / avp-rtc | 0x30220000, 0x30230000 / 0x30240000 |
| PCIe ECAM / window / RAM | 0x40000000 / 0x50000000-4 GiB / 0x100000000 |

- **[V]** Quirks: `V2M_MSI_TYPER` bit 31 set; virtio capabilities in ascending order (macOS 27); root disk is virtio-blk with
  subsystem 0x1100 and Apple's vendor capability (cfg_type 9, vendor 0x106b); AES engine must do AES-256-CBC or macOS 26
  hangs mounting root; avp-rtc ID register +0x40 = 0xf001; HVF reports pair/pre-indexed MMIO with ISV=0, so the monitor must
  decode those instructions; a virtio-net **control queue** loses the network in about 1 of 10 boots of 26.6.2/27.0.1.
- **[V]** PSCI by `hvc #0`. In-kernel vGIC (`kernel-irqchip=on`) works with HVF.
- **[V]** Under Linux KVM on an M2 Pro the same firmware gives SSH in 21.7 s (27.0.1) and 27.4 s (27.2.1).
  https://github.com/steelbrain/experiment-macOS-arm64-on-asahi-linux-arm64
- **Reuse [I, not legal advice]:** dual GPL/LGPL. Shipping it as a separate firmware blob with source offered is the clean way;
  copying its code into our monitor would bring those terms along.

## 2. vphone-hv: a finished Hypervisor.framework monitor under full SIP

Sources, all under https://raw.githubusercontent.com/Lakr233/vphone-cli/main/ : `VPhoneHypervisor/README.md`,
`VPhoneHypervisor/vphone_hv_boot.c`, `vphone_hv_fw.c`, `vphone_hv.h`,
`Research/Host/sip_free_hypervisor_vphone600_verification.md`,
`Research/Host/cross_silicon_benchmark_and_static_translation.md`. Also https://github.com/Lakr233/vphone-cli/pull/1060 .

- **[V]** Now on `main` and used as the VM process for every machine. (The stored copy of the PR page still said draft.)
- **[V]** Host: macOS 15.2+, SIP enabled, ad-hoc signed with only `com.apple.security.hypervisor`. Verified on M1 (26.7.2),
  M2, M3 Ultra, M4, M5 Pro, M6. M5 Max isn't listed.
- **[V]** Guests: `vphone600ap`, `vresearch101ap`, `j410ap` boot chains. **No macOS (`vma2`) guest is mentioned [V]**; the
  firmware code has no vma2/VMAPPLE identifiers.

**Measured per stage** (`--smp 2 --headless`, restore RAM disk, warm cache, ms from start; "launchd" isn't defined exactly)

| Chip | OS | firmware loaded | launchd | first frame | kernel part (launchd - firmware) [I] |
|---|---|---|---|---|---|
| M5 Pro | 26 | 143.0 | 420.1 | 3,666.6 | 277 |
| M5 Pro | 27 | 98.2 | 315.9 | 2,839.4 | 218 |
| M4 | 27 | 67.4 | 274.6 | 2,493.1 | 207 |
| M6 | 27 | 59.0 | 209.1 | 2,343.7 | 150 |

- **[V]** Full iPadOS 27.0.1 from disk on M5 Pro: firmware 36 ms, launchd 355 ms, then **11 s** until its daemon listens and
  13-14 s until HTTP is ready. So nearly all the time is userland.
- **[V]** Disabling about 140 launchd jobs in that guest did **not** shorten the boot (agent answered 5-14 s either way), but
  cut memory about 30%. `Research/Guest/service_trimming.md`. A warning for our trimming plan: measure, don't assume.
- **[V]** An HVF trap costs 625-677 ns; `hv_vm_protect` 146-168 ns. An efficiency core doubled the trap cost (1,469 ns), so
  vCPU threads run at `QOS_CLASS_USER_INTERACTIVE`.

**How it loads the kernel (`vphone_hv_boot.c`)**
- **[V]** Direct load, no iBoot. DRAM at 0x80000000. boot_args: version `0x00020002` at 0x000; virtBase 0x008; physBase 0x010;
  memSize 0x018; topOfKernelData 0x020; device tree VA 0x060, length 0x068; command line 0x06c; memSizeActual 0x478.
- **[V]** Boot-args: `rd=md0 serial=3 debug=0x14e -v keepsyms=1`, or `rd=disk0s1 ...`.
- **[V]** `/chosen`: `dram-base`, `dram-size`, `kernel-ctrr-to-be-enabled`=0, `chip-id`, `board-id`, `unique-chip-id`,
  `random-seed` (64-256 bytes), `boot-manifest-hash` (48 bytes), `system-volume-auth-blob`, `root-snapshot-name`, NVRAM.
  `/defaults/pmap-io-ranges`: 24-byte entries.
- **[V]** `HVC #0x...` rewrites of system registers, GENTER/GEXIT and ERET, plus shadow page tables, exist because these kernels
  use SPTM/TXM. **[I]** We don't need any of that: the macOS VM kernel is built `NO_MONITOR` (no SPTM, TXM, GXF or SPRR), as
  checked against xnu-12377.1.9 in https://github.com/losfair/l4h/issues/200 **[V that the issue says so]**.
- **[V]** Uses `hv_gic_config_*`, virtio 1.0 over PCIe with MSI-X (blk, vsock, net, rng, input, snd); blk queue size 512
  avoids a ring bug in Apple's driver; a 20 µs poll after I/O raised 4K random reads 45-49%.
- **Reuse:** MIT. Its PCI, virtio-blk, vsock, GIC and QoS code is the best starting material for our monitor **[I]**. About 4,000 lines
  at one point in the notes **[V]**, more now.

## 3. kido and KidoDarwin: open XNU through Apple's public Linux loader

Sources: https://github.com/kido-sh/kido (`vmm/kido-vmm.m`, `internal/runtime/vz.go`, `packaging/entitlements/kido-vmm.entitlements`,
`Makefile`, `docs/security.md`), https://github.com/kido-sh/darwin (`loader/kernel/arm64.nix`, `loader/kernel/arm64.c`,
`loader/src/{main,boot,devtree,devtree-fdt}.c`, `nix/image/bake.nix`, `nix/toolchain/kc-arm64.nix`,
`darwin/src/Kernel/xnu/pexpert/pexpert/arm64/QEMUVIRT.h`, `docs/upstream.md`, `LICENSING.md`).

- **[V]** `kido-vmm.m` uses `VZLinuxBootLoader` + `VZGenericPlatformConfiguration`, public headers only; the only entitlement is
  `com.apple.security.virtualization`. Makefile supports Developer ID with hardened runtime. README: macOS 15+, no root.
- **[V]** `kernel` is xnu-loader built as an arm64 Linux `Image`; `initrd.cpio` holds only the kernel collection; the Linux
  command line becomes XNU's boot-args.
- **[V]** The kernel is **not** Apple's: xnu-12377.121.6 (macOS 26.5), `RELEASE`, `PUREDARWIN_ARM64_MACHINE_CONFIG=VIRT`,
  `NO_MONITOR`, 16K pages, `HAS_USER_PAC`, GICv3 with the timer as FIQ (`HAS_GICV3_FIQ`), KC base 0xfffffe0006000000.
- **[V]** 23 kexts, from Apple's open sources and PureDarwin (virtio blk/net, ext4, PCI, `amfi`, `Sandbox`, `PDKeyStore`) plus kido's own virtio-fs, virtio-rng and Metal.
- **[V]** The loader starts with the MMU off, builds an EFI emulation, places the kernel, then jumps. It polls for keys 25 × 20 ms
  (about 500 ms) in `boot_keys_apply`; whether that runs in the VZ path isn't clear from the extract.
- **[V]** Device tree it builds: root `compatible`/`model`; `/chosen` with `dram-base`, `dram-size` (arm_init panics without
  them), `random-seed` 256 bytes (panics if shorter than 4 x SHA-512), a valid NVRAM bank, `memory-map/TrustCache`,
  `root-matching`, `asmb/lp-sip0`; `/cpus` with `state` running/waiting and `timebase-frequency`; `/arm-io` with `uart0` and
  `gic`; `/psci`; `/defaults` (must exist).
- **[V]** Waits cut by boot-args: `kido_rtc_wait=5` and `kido_quiet_wait=0`; both default to 30 s in `IOStartIOKit.cpp`. **[I]** Our
  own XNU should look for the same `waitQuiet`/IORTC waits.
- **[V]** PID 1 is open launchd-842; agent on TCP port 1023 over vmnet, not vsock.
- **[V]** Speed: README "a single `kido run` takes under a second"; site "< 1s" for boot, `sw_vers` and exit. **No per-stage times
  published.** Release 0.6.0: snapshot 138 ms and fork 265 ms on an M5 Max, but that is saved state, which the owner ruled out.
- **[V]** Hard limit: "Apple's own binaries don't run because they target arm64e." So no Xcode, codesign or Simulator.
- **Reuse:** loader BSD-3-Clause, kido files Apache-2.0, Apple parts APSL-2.0. Its corecrypto is an unaudited fork.

## 4. xnulinux and UniXNU: Apple's userland on a source-built kernel

- **[V]** xnulinux builds xnu-12377.121.6, loads it as a Linux module, and runs a macOS 27.2.1 userland from an installed VM disk (modified as listed below).
  Each hosted CPU is a pinned Linux thread. https://github.com/AFK-surf/xnulinux (README, docs/production.md, scripts/)
- **[V]** Independent test, M4 mini, median of 3: SSH **6.62 s** against 11.16 s for Tart; `load_init_program` runs launchd
  **0.7 s after the disk attaches**; the kernel reports a development build. That tester never reached the desktop.
  https://computingforgeeks.com/xnulinux-run-macos-27-on-linux-on-apple-silicon-tested/ . Our docs/boot-time.md says 5 s of
  it is a fixed sleep in the script; I didn't re-check that.
- **[V]** How Apple's userland was made to start: 32 Apple kexts kept (AppleImage4, AMFI, sandbox, apfs, AppleVPKeyStore, ...
  `scripts/apple-kc/keep.txt`); AMFI byte-patched for the platform version; boot-args `amfi_get_out_of_my_way=1 lp-sip0=2050`;
  OS cryptex copied into the system volume, which breaks the seal; static trust cache of that build; nine launchd jobs off
  (watchdogd, coreaudiod, audiomxd, PerfPowerServices, bluetoothd, oahd, ...).
- **[V]** Without `/product` `sub-product-type` and `unique-model`, loginwindow's MDM check waited about 100 s.
- **[V]** Weak spots: 4K pages, posix_spawn 3x slower than native, so a poor host for compile jobs.
- **[V]** UniXNU links Apple's kexts, at their original addresses, against a source-built kernel and refuses any other kernelcache
  than the pinned one. It has patches for a virt platform, virtio-mmio block/console and mounting the OS cryptex.
  https://unixnu.com/concepts/prelink , https://unixnu.com/xnu/patch-reference
- **[I]** Combining kido's loader with an xnulinux/UniXNU-style kernel could start Apple's userland through public VZ. Nobody has
  published that. It means maintaining a kernel fork and patched AMFI per release.

## 5. Others

- **QEMU `vmapple`** still documents macOS 12 guests only **[V]** https://www.qemu.org/docs/master/system/arm/vmapple.html .
  steelbrain's patch gets 13.6-26.6.2 to the desktop through iBoot by nop-ing the 19 PAC spins and adding
  `/filesystems/DoNotUseSEP` **[V]** https://gist.github.com/steelbrain/c50a281d8f10154ef7e38f4863fc89df
- **darwin-vm / qemu-sptm** (jprx, jaredwy): direct boot of bare-metal macOS 26.6/27.0 and iOS kernels to a root shell from the
  recovery RAM disk, in QEMU **emulation**; no HVF mentioned **[V]** https://github.com/jaredwy/darwin-vm . Shows Apple's
  recovery RAM disk needs only kernel, device tree, trust cache and `rd=md0`.
- **PureDarwin** 2026.12: arm64 QEMU `virt` image boots to a shell; VZ not mentioned **[V]**
  https://puredarwin.org/handbook/release-notes/2026.12.html
- **steven-michaud gist**: a KDK `kernel.release.vmapple` collection boots inside a VZ guest only after patching the three iBoot
  stages; example 14.4 **[V]** https://gist.github.com/steven-michaud/16cff5628850799e428a2f2c56029677 . With Ambrosia the
  iBoot patches would not be needed **[I]**.
- **vmapple-cli** (Lakr233): macOS 13.6-27.2 under KVM **[S]**, from the l4h issue; the repo itself wasn't found by search.
- **ios26-hypervisor-research**: static analysis of iOS only, boots nothing **[V]**.
- **orchard**: macOS 13 through AVPBooter in emulation on x86 Linux **[V]**.
- **libkrun, super-tart, Inferno, Aleph/Trung Nguyen, vrevm**: one combined search each way turned up no project of theirs that
  boots macOS XNU on HVF without iBoot. I didn't read their code, so treat this as "not found", not "doesn't exist".

## 6. What this suggests for our monitor

1. **[I]** Boot Apple's own vma2 kernelcache, not a source-built one: unmodified AMFI, dyld cache, cryptexes and Xcode, with only
   19 `nop`s. Ambrosia proves this on HVF with the public entitlement.
2. **[I]** Write a small monitor that does Ambrosia's work in the host process: no firmware, no APFS reader (extract the boot
   objects once at image build), keep the unpacked and patched collection as a file and map it copy-on-write.
3. **[I]** Take device code from vphone-hv (MIT); take facts, not code, from Ambrosia, or run Ambrosia as is for the first test.
4. **[I]** Build the image with VZ (install, trim) and only run it with our monitor.
5. **[I]** Ambrosia as is, with patched QEMU, is a cheap first experiment and gives a kernel/userland timeline before we write code.

## Open questions only a test on a Mac can answer

- Kernel entry to launchd for macOS 26.x vma2 on an M5 Max. No one has published it.
- How much of Ambrosia's 10-25 s is QEMU and Ambrosia, and how much is launchd and stock services.
- Whether trimming helps. vphone's iOS result says it may not; xnulinux's 6.62 s says it may.
- Whether macOS 26.7.x boots under Ambrosia, and whether M5's memory tagging or newer PAC changes anything.
- Whether Xcode, codesign, the Simulator and the keychain work with no SEP, no Metal device and shared PAC keys.
- Whether the kernelcache accepts our own virtio-vsock device at early boot.
- Whether hardened-runtime Developer ID signing is accepted for `com.apple.security.hypervisor` in our PKG (kido shows it for
  the virtualization entitlement only).

## What this means for boot time

- **[V]** Monitor start to launchd takes 0.2-0.4 s for Apple's PCC kernels on M4-M6, with public APIs and SIP on.
- **[I]** For macOS vma2, expect roughly 0.3-0.7 s to launchd once the kernel is loaded directly: fewer traps than vphone (no SPTM),
  but more kexts, APFS with a sealed root, and the cryptex. This is an estimate, not a measurement.
- **[I]** So firmware and kernel stop being the problem. The 3 s target is then decided by launchd and userland up to our agent.
- **[I]** Removing iBoot saves about 1-2 s at most compared with VZ, going by the 2-3 s in docs/boot-time.md for VZ start, iBoot and kernel.

## Not read

- GitHub folder listings (`/tree/...`) refused fetching (robots), so files were found only through links and names.
- https://github.com/0xJacky/vphone-cli/pull/5 , https://github.com/lilco-dev/lilbox/issues/185 : fetch service rate limit, every try.
- `jprx/darwin-vm` `xnuboot.c` (error at that address), orchard's `TECHNICAL.md`.
