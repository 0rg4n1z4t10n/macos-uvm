# what the VMAPPLE XNU kernel expects when a VMM enters it directly

Source tag: **xnu-12377.121.6** (newest tag on 2026-12-24; kido's README ties it to macOS 26.5). No macOS 27 XNU tag was
in the list, so every macOS 27 statement below comes from third parties, not Apple source.

**How far to trust [V].** Pages were read with WebFetch. Small headers came back verbatim (VMAPPLE.h, boot.h, hv_hvc.h,
apple_arm64_common.h). Large .c/.s files came back as a reader model's description with short quotes, sometimes cut at
100,000 characters. So function names and strings are given, line numbers are not, and "X is absent from this file" is
weaker than "X is present". Check the exact lines before coding against them.
Not read: see "Gaps" at the end.

XNU = https://raw.githubusercontent.com/apple-oss-distributions/xnu/xnu-12377.121.6/
AMB = https://raw.githubusercontent.com/steelbrain/ambrosia/master/ (GPL-2.0-or-later OR LGPL-3.0-or-later)

## 0. The surprises
- **[V] It has been done with Apple's own shipped kernels, on the public Hypervisor API.** Ambrosia is boot firmware that
  replaces both AVPBooter and iBoot on QEMU's `vmapple` machine and enters the stock kernelcache itself. Its table lists
  12.6, 13.6, 14.6.1, 15.6.1, 26.6.2, 27.0.1 and 27.2.1 working under HVF. SSH answers "about 10 to 25 seconds after QEMU
  starts" on an ordinary installed guest. https://github.com/steelbrain/ambrosia
- **[I] So skipping Apple's firmware is not enough by itself:** 10-25 s without iBoot is no better than the 11.16 s stock
  Tart figure in docs/boot-time.md (different Macs and guests, so only a rough comparison).
- **[V] The real blocker is `hvc #0` for pointer-authentication keys.** macOS 14+ kernels spin forever on
  `hvc #0; cbnz x0, .` when the call fails, and public Hypervisor.framework fails it without exiting to the VMM. 19 sites
  in 14.6.1 to 27.2.1; none in 13.6. Known fix: turn each `cbnz` into `nop`.
  (AMB docs/internals/replacing-iboot.md; https://gist.github.com/steelbrain/c50a281d8f10154ef7e38f4863fc89df)
- **[V] SIP state is just a device tree property** (`/chosen/asmb` `lp-sip0`, XNU bsd/kern/kern_csr.c). Whoever builds the
  tree chooses it per boot, with no trip to recovery.

## 1. Entry (XNU osfmk/arm64/start.s, osfmk/arm/arm_init.c, pexpert/pexpert/arm64/boot.h)
- [V] `_start` branches to `start_first_cpu`; "x0 - Boot args" (physical address), saved with `mov x20, x0`.
- [V] It masks DAIF, installs `LowExceptionVectorBase`, then reads virtBase, physBase, memSize and bootFlags.
- [V] No CurrentEL, HCR_EL2 or `hvc` use was reported in start.s. [I] So the VMM must enter at EL1. Ambrosia does: EL1,
  MMU and caches off, `TCR_EL1`/`TTBR0_EL1`/`VBAR_EL1` zero, FP enabled, x0 = boot args, other registers zero, boot CPU
  alone, caches cleaned to the point of coherency (AMB docs/boot-process.md).
- [V] Slide: there is no slide argument. The kernel derives it from where it sits: header address, or header minus first
  segment `vmaddr` when `MH_DYLIB_IN_CACHE` is set. So **the booter does KASLR by placement**.
- [V] Alignment: a comment says iBoot guarantees the kernelcache base "will begin on an L2 boundary" (32 MiB with 16K
  pages [I]). Ambrosia puts the KC at a random 16 KiB page in RAM's first 32 MiB, slides 32-512 MiB in 16 KiB steps, and
  keeps `virtBase - physBase` a multiple of 32 MiB.
- [V] Bootstrap tables: V=P and KVA maps, up to 8 pages; then `common_start` sets TCR/TTBR/MAIR/SCTLR and returns into
  `arm_init`. The SCTLR read-back check is skipped on VMAPPLE.
- [V] `boot_args` in this tag (header verbatim; offsets computed by me and matching Ambrosia's bootargs.rs and the gist):

| Offset | Field | Offset | Field |
|---|---|---|---|
| 0 / 2 | Revision / Version (u16) | 88 | machineType (u32) |
| 8 | virtBase | 96 | deviceTreeP |
| 16 | physBase | 104 | deviceTreeLength (u32) |
| 24 | memSize | 108 | CommandLine[1024] |
| 32 | topOfKernelData | 1136 | bootFlags |
| 40 | Video (6 x u64) | 1144 | memSizeActual; total 1152 |

- [V] 12.6/13.6 have a 608-byte command line (bootFlags 720, memSizeActual 728). The header knows revisions 1 and 2;
  Ambrosia writes revision **3**, version 2, for 12.6 through 27.2.1.

## 2. Platform configuration
- [V] pexpert/pexpert/arm64/VMAPPLE.h: `NO_MONITOR`, `NO_ECORE`, `HAS_PARAVIRTUALIZED_CTRR`, `CPU_HAS_APPLE_PAC`,
  `HAS_PARAVIRTUALIZED_PAC`, `HAS_GIC_V3`, `HAS_ARM_FEAT_SME`, `HAS_ARM_FEAT_SME2`, `HAS_ARM_FEAT_PAN3`, `__ARM_16K_PG__`,
  `__ARM_MIXED_PAGE_SIZE__`, `PL011_UART`, `PLATFORM_PANIC_LOG_DISABLED`.
- [V] board_config.h: `MAX_CPUS` 32, `MAX_CPU_CLUSTERS` 1, `USE_APPLEARMSMP`.
- **[V] No SPTM/TXM on VMAPPLE in this tag:** makedefs/MakeInc.def lists
  `SPTM_ENABLED_SOCS_MacOSX = t6000 t8112 t6020 t8122 t6030 t6031 t6041 t6050 t8132 t8142`, without VMAPPLE.
  board_config.h sets `XNU_MONITOR` only for T6000/T8101/T8103, so [I] no PPL either, and no GXF/SPRR need in the kernel.
- [I] macOS 27 looks the same: Ambrosia boots 27.2.1 with the `SPTM` and `TXM` memory-map entries marked absent.
- [V] Integrity is `KERNEL_INTEGRITY_PV_CTRR` (apple_arm64_common.h): no KTRR/CTRR registers. `machine_lockdown()` calls
  `rorgn_lockdown()`. platform_tests.c says an older host may not support it and then it is treated as disabled.
  osfmk/arm64/amcc_rorgn_pv_ctrr.c is listed in files.arm64 but **returned an error when fetched**, so its hypercall is
  unknown to us. Ambrosia deletes the `avp-ctrr` node and "the kernel then skips the lockdown".
- [V] GICv3 (pexpert/arm/pe_fiq.c): needs `/arm-io/gic` with a `reg` of four 64-bit values (distributor base/size,
  redistributor base/size, relative to the SoC base); panics if missing, unmappable, or no redistributor matches MPIDR.
  Waits up to 1 s for a sleeping redistributor. Enables PPI 27 and Group 0.
- [V] Timer: the virtual timer (PPI 27) arrives as **FIQ**; `sleh_fiq` reads `ICC_IAR0_EL1` and writes `ICC_EOIR0_EL1`.
- [V] UART: PL011, `compatible = "arm,pl011"`, polled, no IRQ, baud rate not programmed (pexpert/arm/pe_serial.c).

## 3. Hypercalls (XNU osfmk/arm64/hv_hvc.h, pac_asm.h, arm64_hypercall.c)
| ID | Name | Needed to boot? |
|---|---|---|
| 0xC1000000 | VMAPPLE_PAC_SET_INITIAL_STATE | yes: `cbnz x0, .` spins on failure |
| 0xC1000003 | VMAPPLE_PAC_SET_B_KEYS | yes, same spin |
| 0xC1000004 | VMAPPLE_PAC_SET_EL0_DIVERSIFIER | yes, same spin |
| 0xC1000001/2/5/6 | GET_DEFAULT_KEYS, SET_A_KEYS, SET_EL0_DIVERSIFIER_AT_EL1, SET_G_KEY | callers not found |
| 0xC10000F0 | VMAPPLE_PAC_NOP | no: probe in `hvg_is_hcall_available` |
| 0xC3000003 / 4 | GET_MABS_OFFSET / GET_BOOTSESSIONUUID | no: returns HVG_HCALL_UNSUPPORTED |
| 0xC3000005 / 6 | VCPU_WFK / VCPU_KICK | no: paravirtual ticket locks |
| 0xC6000000+ | nested virtualization service | no |

- [V] XNU's own source has only three PAC `hvc` macros; they expand to the 19 sites counted in shipped kernels (count
  from the gist; the expansion is [I]).
- **[V, one person's probe on macOS 27.0.1, M5 Pro]** Public Hypervisor.framework answers 0xC1... and 0xC6... itself with
  0xffffffff, so the VMM never sees them. PSCI and 0x80.../0xC2... do exit. `hvc #1` and `smc` also exit.
  https://github.com/nixidae/nixidae/issues/1168
- [V] Two ways round it: (a) `nop` the spins and preload all five keys on every CPU; (b) rewrite `hvc #0` to `hvc #1` and
  serve the calls in the VMM.
- [V] Cost of (a): all processes share one key set, with no per-process B keys or EL0 diversifier. Secondary CPUs need the
  keys too: Ambrosia writes 152 bytes into the padding of the kernel's reset-vector page.
- [V] CPU start: AppleARMSMP.cpp `PE_cpu_start_internal` calls `gPMGR->enableCPUCore(cpu_id, reset_vector_pa)` under
  APPLEVIRTUALPLATFORM. No PSCI was found in the XNU files read; [I] a closed platform kext does it. QEMU's vmapple uses PSCI over HVC.
- [V] QEMU's vmapple also has pvpanic MMIO. No XNU reference to it turned up in what I read.

## 4. Device tree
**Fatal if missing [V]:**
- `/chosen` `random-seed`: `panic("no random seed")`; needs 256 bytes or "Expected %u seed bytes from bootloader".
  (pexpert/gen/pe_gen.c, osfmk/prng/prng_random.c)
- `/chosen` `dram-base`, `dram-size` (arm_init.c panics).
- `/chosen/memory-map` node (asserted in `arm_vm_prot_init`).
- `/cpus` with at least one child whose `state` is `"running"`; each child needs `state` and `reg` (machine_routines.c).
- `/arm-io/gic` `reg`, as above.
- `/defaults`: "must exist" for `serial_init`; its `serial-device` phandle picks the UART. No phandle means no serial.

**Silently wrong if missing [V]:**
- `/arm-io` `ranges`, `device_type`: without `arm-io`, `pe_identify_machine` returns early and serial is skipped.
- `/cpus/*` `timebase-frequency`: default 24 MHz. Ambrosia fills it from `CNTFRQ_EL0`.
- A node with `interrupt-controller` = `master` and one with `device_type` = `timer` (pe_identify_machine.c).

**Root and boot identity [V]:** `boot-uuid`, `apfs-preboot-uuid`, `associated-volume-group`, `boot-objects-path`,
`boot-manifest-hash`, `root-matching` (iokit/bsddev/IOKitBSDInit.cpp).

**Security [V]:** `/chosen/asmb` `lp-sip0` (SIP bits), `lp-sip1` (allows unauthenticated root), `/chosen`
`osenvironment` = `recoveryos` or `darwinos-ramdisk` (allows unrestricted FS). (kern_csr.c)

**memory-map entries XNU reads [V]:** `TrustCache`, `AuxKC`, `AuxKC-mach_header`, `RAMDisk`. Ambrosia also writes
`BootKC` and `BootKC-rx/-ro/-rw/-le/-entry/-virt/-exception...`; `Kernel-__TEXT...` names were not seen in either place.

**Easiest route [V]:** don't write a tree from nothing. Ambrosia reads the guest's own template from Preboot and fills it,
removing `gfx`, `iosurface-mapper`, `avp-ctrr` and the unused clock, and keeping `avp-sealed-registers` ("without the
node, 27.0.1 doesn't reach userspace's network"). The property list is in AMB crates/ambrosia/src/tree.rs.

**Conflicting reports [V]:** the gist adds `/filesystems/DoNotUseSEP` because APFS panics from macOS 15 without a SEP;
Ambrosia's later docs say its tested builds mount without it.

## 5. Kernel collection
- [V] `arm_slide_rebase_and_sign_image()` (arm_init.c): for `MH_FILESET` it calls `kernel_collection_slide`,
  `PE_set_kc_header`, `kernel_collection_adjust_mh_addrs`, `OSRuntimeSignStructorsInFileset`. **The kernel applies its own
  chained fixups and PAC signatures; the booter only copies bytes.**
- [V] File offsets equal virtual offsets, so the KC unpacks straight to its run address as one block: 216 entries and
  0x4dac000 bytes (81.4 MB) on 27.0.1. Payload is LZFSE in IM4P (stored uncompressed on 12.6).
- [V] Order in memory, low to high: AuxKC, trust caches, KC, then device tree and boot args. `arm_vm_prot_init` panics if
  the trust cache or EXTRADATA is above `segLOWEST`, or `auxkc_base` is not below it.
- [I] Those two lines conflict: Ambrosia's docs put the device tree **above** the KC, while the EXTRADATA panic wants it
  below. Probably EXTRADATA covers the tree only when `SecureDTIsLockedDown()`. Read the lines before choosing a layout.
- [V] `topOfKernelData` is the first free physical page: `first_avail_phys = avail_start = args->topOfKernelData`.
- [V] No permissions are needed from the booter: the bootstrap map is loose and `arm_vm_prot_finalize` tightens it later.
- [I] For stage 2, map RAM read/write/execute.
- [V] A RAM disk works: `RAMDisk` in memory-map becomes `md0`, and `rd=md0` roots from it.

## 6. Boot arguments and where time can go
No time below is measured; Apple's source gives timeouts, not durations.

| What | Where [V] | Expected effect [I] |
|---|---|---|
| Missing RTC: `IOKitInitializeTime` waits **30 s** for `IORTC` | IOStartIOKit.cpp | provide the clock the tree names |
| Root wait: 60 s in RELEASE, 5 s sleep per mount retry; 30 s for `IOBSD` | IOKitBSDInit.cpp | only on misconfiguration |
| `io=` flag kIOWaitQuietBeforeRoot | IOKitBSDInit.cpp | adds a wait; never set it |
| Page array: every page initialised before boot goes on; delayed pages are x86 only | vm_resident.c `pmap_startup` | grows with RAM: **use less RAM** |
| `fill` | vm_resident.c | 0 in RELEASE; don't set |
| `serial=` (bits: OUTPUT, INPUT, SYNCDRAIN, ON_DEMAND, NO_IOLOG, DKLOG), `drain_uart_sync` | arm_init.c | polled PL011: at least two MMIO exits per character. Off for speed |
| `-v` | README | more console text, slower |
| `cpus=N`, `cpumask=` (never both: panic) | machine_routines.c, arm_init.c | fewer secondary CPU starts, less parallel matching |
| `maxmem=` MB | arm_init.c | giving the VM less RAM is cleaner |
| `-x` safe boot, `-s` single user | bsd_init.c | `-s` defers IOKit matches; not useful for CI |
| `-minimalboot` | bsd_init.c | "minimal userspace environment" request; worth a test |
| `wfe_events_sec`, `max_wfe_us`, `wfi` | machine_routines.c, cpu.c | idle behaviour, not boot |
| `enable_sme=0` | arm_init.c | skips SME setup; tiny |
| `use_contiguous_hint` | arm_vm_init.c | leave on |
| `wdt=-1` | IOKitBSDInit.cpp, arm_init.c | debugging only |

- [I] Shipped guests run a RELEASE kernel, so KASAN, XNUPOST and `kernPOST` tests don't apply.
- [I] Fixed costs worth measuring: unpacking 81 MB of LZFSE (the VMM can do it once and map a cached copy), fixups and
  PAC signing of the whole KC, page array init, IOKit matching of kexts for devices we don't have.
- **corecrypto self-tests:** not established. No source read shows a `fips_mode` or `fipspost_trace` effect or a duration.

## 7. Hypervisor.framework
- [V] Public GIC (`hv_gic_create`, `hv_gic_set_spi`, `hv_gic_send_msi`, ...) and EL2 (`hv_vm_config_set_el2_enabled`)
  date from June 2024, IPA granule down to 4 KB from June 2025.
  https://developer.apple.com/documentation/updates/hypervisor.md
- [V] vCPUs have no reset state: the VMM sets every register, and the entry exception level through `HV_REG_CPSR`.
  https://developer.apple.com/forums/thread/775546
- [V] Private ISA: a QEMU RFC patch ("do not merge") sets the VM config's private ISA to **3** before `hv_vm_create` and
  swaps `com.apple.security.hypervisor` for **`com.apple.private.hypervisor`**; its author says running it needs SIP off
  and AMFI bypassed. 3 is enough for vmapple; GXF (vresearch1) needs 4.
  https://patchew.org/QEMU/20260324204855.29759-1-mohamed@unpredictable.fr/20260324204855.29759-8-mohamed@unpredictable.fr
- [V, one person's probe] With the public entitlement only ISA mode 1 works; others return HV_DENIED (nixidae 1168).
- [V] macOS 13+ guests make MMIO accesses with no syndrome (ISV=0), so the VMM must decode the instruction (AMB
  docs/machine.md, nixidae 1168).
- [V] The Apple paravirtual GPU path hits `msr S3_6_C15_C8_3`, refused by public HVF; headless avoids it (nixidae 1168).
- Exact private function names, and APRR/SPRR/TSO controls: not established.

## 8. Practical shape of a direct boot [I, from the above]
1. Read KC, tree template, trust caches and manifests from Preboot once per image; cache the KC unpacked and `nop`-ed.
2. Per boot: map or copy the KC at a random slide, fill the tree, write boot_args, set PAC keys, enter at EL1.
3. Provide GICv3, PSCI over HVC, virtual timer on PPI 27, PL011 (or none), the RTC the tree names, virtio-blk/net on PCIe.
Ambrosia expects RAM at 4 GiB, unlike stock QEMU's 0x70000000. Its licence matters if we copy code rather than facts.
Patching Apple's kernel in guest memory needs no change to files on disk, but it is a modified kernel.

## Open questions only a test on a Mac can answer
1. Kernel entry to launchd time for a stock KC, with 2, 4 and 8 GB RAM, and 1, 2, 4 CPUs.
2. Whether macOS 26.7.2 on an M5 Max answers 0xC1... the same way as the 27.0.1 / M5 Pro probe.
3. Whether Apple's `hv_gic_create` GIC delivers PPI 27 in Group 0 as FIQ to this kernel.
4. `CNTFRQ_EL0` seen by the guest on M5, versus the 24 MHz default.
5. Duration of fixups, page init, IOKit matching and corecrypto start (kernel log timestamps).
6. Whether userland (dyld, launchd, Xcode tools, Simulator) is fully happy with one shared PAC key set.
7. Whether macOS 27 still boots with `avp-ctrr` removed on this host.
8. Whether `-minimalboot` does anything useful on a RELEASE kernel.

## What this means for boot time
- Direct entry with Apple's stock kernel is feasible with only `com.apple.security.hypervisor`. It removes AVPBooter and
  iBoot, and lets us control SIP, boot args, RAM disk and the device list.
- It does not by itself reach 3 s. Ambrosia's 10-25 s shows most time is after kernel entry, so the trimmed userland
  still matters most.
- Cheap wins to try first: small RAM, serial off, a tree with only the devices we emulate, a working RTC, a cached
  unpacked KC.

## Gaps (not read)
- Not reached: IOService.cpp, IOKitDebug.h, OSKext.cpp, zalloc.c (so
  `kextlog`, `io=` values, `-zc`/`zlog`), Hypervisor vCPU and memory pages (exit reasons, IPA size calls).
- `load_init_program` in kern_exec.c is past the readable part of the page.
- amcc_rorgn_pv_ctrr.c, amcc_rorgn_common.c and config/MASTER.arm64.VMAPPLE returned errors.
- vphone-cli's Research folder is closed to the fetcher, so its "public entitlement only" monitor was not re-checked.
- GitHub directory pages for XNU and vphone-cli refused the fetcher.
