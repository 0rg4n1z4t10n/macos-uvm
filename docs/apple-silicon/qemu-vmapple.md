# QEMU `vmapple`: the platform an arm64 macOS guest expects (2026-12-24)

How read: QEMU files marked (src) were downloaded from gitlab.com/qemu-project/qemu `master` (VERSION 11.2.50) and read in full.
GitHub, patchew, XNU and Apple pages were read through WebFetch, which returns a model's extraction of the page, so exact
values from those are **[V*]**: stated by the cited page as extracted, not seen by me as raw text. Re-read the file before coding against them.
**[I]** = inferred.

## 0. Headlines
- **[V*]** macOS 12.6, 13.6, 14.6.1, 15.6.1, 26.6.2, 27.0.1 and 27.2.1 all boot on **public** Hypervisor.framework, SIP on in the
  guest, with an open firmware that replaces AVPBooter **and** both iBoot stages and enters XNU itself: *Ambrosia*, Rust,
  GPL-2.0+/LGPL-3.0+. It needs a patched QEMU `vmapple`. https://github.com/steelbrain/ambrosia
- **[V*]** Best published times: Ambrosia "Under HVF a guest answers SSH about 10 to 25 seconds after QEMU starts" (README);
  macOS 14.8.7 to SSH in about 14 s, 26.6.2 in 25 s, 15.7.7 in 48 s headless on an M5 Pro (nixidae#1168). Nobody publishes ~3 s,
  nor a firmware/kernel/launchd split. https://github.com/nixidae/nixidae/issues/1168
- **[V*]** virtio-vsock from a non-Apple VMM works: a custom QEMU device bound macOS's own `AppleVirtIOSocket`
  (187 MB/s host to guest, 121 MB/s back; 20/20 echoes) (nixidae#1168).
- Upstream QEMU docs still say macOS 12 guests only. That is out of date with respect to out-of-tree work, correct for `master`.

## 1. Platform, from QEMU `master` (src)
### Memory map, `hw/vmapple/vmapple.c` `memmap[]` **[V]**
| Region | Base | Size | IRQ (`irqmap[]`, SPI number) |
|---|---|---|---|
| Firmware RAM (reset PC) | 0x00100000 | 0x00100000 | |
| Config block (RAM) | 0x00400000 | 0x00010000 | |
| GIC distributor | 0x10000000 | 0x00010000 | |
| GIC redistributors | 0x10010000 | 0x00400000 (0x20000 per CPU, max 32) | |
| UART PL011 | 0x20010000 | 0x00010000 | 1 |
| RTC PL031 | 0x20050000 | 0x00001000 | 2 |
| GPIO PL061 (pin 3 = power key) | 0x20060000 | 0x00001000 | 5 |
| pvpanic MMIO | 0x20070000 | 2 | |
| bdif | 0x30000000 | 0x00200000 | |
| gfx | 0x30200000 | 0x00010000 | 0x11 |
| iosfc (IOSurface mapper) | 0x30210000 | 0x00010000 | 0x10 |
| AES 1 / AES 2 | 0x30220000 / 0x30230000 | 0x4000 each | 0x12 |
| PCIe ECAM | 0x40000000 | 0x10000000 | |
| PCIe MMIO | 0x50000000 | 0x1fff0000 | INTx 0x20..0x2f |
| RAM | 0x70000000 | -m | |

- **[V]** GICv3, `NUM_IRQS` 256 external; virtual timer on PPI 27. No ITS, no MSI in `master`. No watchdog device.
- **[V]** `vmapple_reset()`: CPU0 PC = 0x00100000. Others `start-powered-off`, brought up by PSCI over **HVC**. `has_el2`/`has_el3` off.
  CPU type `host`. `max_cpus` 32.
- **[V]** `arm_load_kernel` is called with `firmware_loaded = true`, `skip_dtb_autoload = true`, and `-bios` is mandatory
  ("No firmware specified", exit 1). So stock QEMU has no direct macOS kernel path.
### Regions missing from `master` but used by real guests
- **[V*]** GICv2m at **0x1fff0000**, 64 KiB, `base-spi` 0x80, `num-spi` 128 (patch "vmapple: add gicv2m",
  patchew 20260916100021.73825-1, 8/10), and "macOS expects bit 31 of MSI_TYPER to be set" (9/10).
- **[V*]** avp-rtc at **0x30240000**: +0x00 microsecond counter, +0x40 ID reads 0xf001 (Ambrosia docs/machine.md; aquarat docs/NOTES.md, SPI 0x13).
  Without it `timed` on 14+ resets the clock on each boot.
- **[V*]** avp-ctrr 0x30260000, avp-sealed-registers 0x30270000 (the latter's *node* must stay for SSH on 27.0.1) (machine.md).
- **[V*]** DMA doorbell 0x004ffff8, 8 bytes: must be absorbed; an external abort there panics the kernel (machine.md).
- **[V*]** Ambrosia moves **RAM to 0x100000000** and widens PCIe MMIO to 0x50000000 + 0xb0000000. XNU follows the device tree, so the
  addresses are not sacred. AVPBooter does not boot that layout (its stack is at 0x70053ff0).
### Config block, `hw/vmapple/cfg.c` `VMAppleCfg` **[V]**
- 0x000 version=2; 0x004 nr_cpus; 0x008 unk1=1; 0x00c unk2=1; 0x010 unk3=0x20; 0x014 unk4=0; 0x018 ecid u64; 0x020 ram_size u64;
  0x028 run_installer1; 0x02c unk5=1; 0x030 unk6=1; 0x034 run_installer2; 0x038 rnd; 0x03c unk7=0; 0x040/48/50/58 MACs en0/en1/wifi0/bt0;
  0x100 cpu_ids[0x80].
- **Trap: QEMU's own offset comments are wrong after cpu_ids** (`cpu_ids[0x80]` is 0x200 bytes, not 0x80). Compiled offsets: scratch **0x300**,
  serial **0x500** (32), region "D/A" **0x520**, model "VM0001" **0x540**, unk9 0x560, unk10=1 **0x580**, soc_name "Apple M1 (Virtual)" **0x584**,
  size 0x5a8. Ambrosia's machine.md independently lists 0x500/0x520/0x540/0x584.
### bdif, `hw/vmapple/bdif.c` **[V]**
- Device select in offset & 0xffff0000: root 0x0, aux 0x10000, usb 0x100000. Regs: +0x0 status=1, +0x4 cfg=2, +0x8 =0x420, +0x10 busy/ready=1,
  +0x400 =1, **+0x408 command** (guest-physical address of request), +0x420 next device, +0x434 =0.
- Request = 3 x {u64 addr, u32 len, u32 flags}: sector header (16 bytes, sector number at +8), data (flags 0x00030001 read, 0x00010001 write),
  1-byte status. Synchronous, polled, 128 MiB cap. Writes unimplemented: "iBoot only reads". Only firmware uses it.
### virtio-blk, `hw/vmapple/virtio-blk.c` **[V]**
- PCI 106b:**1a00**, class SCSI storage. Modern-only virtio (`disable-legacy=on`).
- "Apple abuses the field for max_secure_erase_sectors as type id": **1 = root, 2 = aux** (enum order in qapi/virtio.json). Config offset 0x3c **[I]**, from the virtio layout.
- `VIRTIO_BLK_T_APPLE_BARRIER` = 0x10000, answered OK as a no-op.
- **[V*]** Newer guests with FileVault off do not boot without a vendor PCI capability: `cfg_type` 9, vendor 0x106b, 14 bytes, bit 0 = no
  encryption required (patch 10/10 v8). machine.md adds subsystem ID 0x1100, and **capabilities in ascending order for macOS 27**.
### AES, `hw/vmapple/aes.c` **[V]**
- FIFO at 0x200 (max 9 words); commands KEY 1, IV 2, DATA 5, STORE_IV 6, FLAG 8 (raise IRQ bit 27). Reset status 0x3f80, q_status 2.
  Built-in key slots 1-3 are placeholders (first byte 1, 2, 3).
- **[V*]** Needed at runtime: AES-256-CBC when macOS 26 mounts the root volume; a failing engine leaves the guest idle before launchd (machine.md, NOTES.md).
### Graphics, `hw/display/apple-gfx-mmio.m` **[V]**
- ParavirtualizedGraphics.framework `PGDeviceDescriptor` (`usingIOSurfaceMapper`) plus private `PGIOSurfaceHostDevice`. Host 15.4+ removed the old memory
  callbacks, 27 the old constructor **[V*]** (patch 5/10 v8).
- **[V*]** Optional: Ambrosia deletes the `gfx` and `iosurface-mapper` nodes and still reaches SSH (boot-process.md). No GUI session then.

## 2. Which guests, and what stops them
- **[V]** docs/system/arm/vmapple.rst (`master`): "newer versions than 12.x are currently NOT supported". **[V*]** Phil Dennis-Jordan: "Versions 13+
  currently fail during early boot", no cause given (patchew 20241223221645).
- Causes since identified, all **[V*]**:
  | From | Blocker | Fix | Source |
  |---|---|---|---|
  | 13 | MMIO with ISV=0 (load/store pairs, SIMD, pre-indexed; XNU's GICR setup is `str w9,[x8,#128]!`); QEMU `assert(isv)` | decode the instruction in the VMM | patch 4/10 v8; machine.md; NOTES.md |
  | 14 | PAC `hvc #0` fails, then `cbnz x0, .` spins | see section 3 | boot-process.md; Mediouni, 2026-03-25 |
  | 14.6.1+ | PCIe driver wants MSI | GICv2m + TYPER bit 31 | machine.md |
  | 14.6.1 only | panics on 256-byte SME vectors | hide SME | machine.md |
  | 26 | AES must work; FileVault-off capability | above | |
  | 26, 27 | about 1 boot in 10 never gets network: used ring programmed inside the available ring | drop virtio-net control queue, or relocate the ring (17/203 failures down to 0/200) | machine.md; NOTES.md, PERFORMANCE.md |
  | 27 | iBootStage1 panics (unmapped log write); PCI capability order | bypass iBoot; ascending order | nixidae#1168 |
- **[V*]** SEP is not needed: the VMA2 restore log shows "no SEP" steps skipped (gist nick-botticelli/5398b9c3).
- **[V]** Upstream status: `git log hw/vmapple` has nothing functional after the 2025-03-04 merge; Mohamed Mediouni's v8 (2026-09-16, 10 patches) is **not merged**.
- **[V*]** On KVM/Asahi: aquarat/apple-macos-arm64-vm-guest (13 and 26, ephemeral CI runners) and vintoware/omvm (26.4, SSH in ~25 s).
### Loading the kernel directly
- **[V*]** Yes, Ambrosia does the whole job of iBoot from outside Apple's chain (docs/boot-process.md):
  reads `/<G>/boot/<H>/System/Library/Caches/com.apple.kernelcaches/kernelcache`, `usr/standalone/firmware/devicetree.img4`, `root_hash.img4`,
  `FUD/StaticTrustCache.img4`; unpacks LZFSE/LZSS; places the `MH_FILESET` (27.0.1: 216 entries, 0x4dac000 bytes) without applying fixups (kernel does);
  patches the device tree; writes boot_args **Revision 3, Version 2**; enters at `LC_UNIXTHREAD` PC, EL1, MMU/caches off, DAIF masked, x0 = boot_args PA.
- **[V*]** Only 27.5 MB in 412 requests are read before kernel entry on 27.0.1. It also has a restore path with a RAM disk (`rd=md0`).
- **[I]** An own VMM can do all of this on the **host** before the first vCPU instruction, with no guest firmware, bdif, or config block. No public project does that for macOS that I found.
- **[V*]** `BootArgs = "serial=3 -v"` puts the kernel log on the UART; kernel patches and extra kexts are config entries (docs/configuration.md).

## 3. HVF specifics
- **[V*]** XNU `osfmk/arm64/hv_hvc.h`: PAC SET_INITIAL_STATE 0xC1000000, GET_DEFAULT_KEYS ..01, SET_A_KEYS ..02, SET_B_KEYS ..03, SET_EL0_DIVERSIFIER ..04,
  ..AT_EL1 ..05, SET_G_KEY ..06, NOP 0xC10000F0; OEM: GET_MABS_OFFSET 0xC3000003, GET_BOOTSESSIONUUID ..04, VCPU_WFK ..05, VCPU_KICK ..06.
  `machine_routines_asm.s`: `hvc #0; cbnz x0, .`.
- **[V*]** Mediouni: "Apple PAC is paravirtualised and not trappable by the VMM without patching the 'hvc #0' to something else."
- Three known ways round it, all **[V*]**:
  1. **Patch the kernel**: nop each `cbnz x0, .` (0xb5000000) right after `hvc #0` (0xd4000002). 19 sites in 14.6.1 to 27.2.1, none in 12.6/13.6. The VMM must then
     load one set of five PAC keys on *every* CPU, because XNU never writes them. Cost: no per-process B keys, no EL0 diversifier. SIP stays on, no entitlement.
  2. **Rewrite `hvc #0` to `hvc #1`**, which does exit to the VMM (nixidae: 40 of about 61 sites).
  3. **Private ISA**: `_hv_vm_config_set_isa(config, 3)` with `com.apple.private.hypervisor`; needs SIP off and AMFI bypassed on the **host** (patch 7/7 v7). vresearch1/iOS needs level 4 (GXF).
- **[I]** Way 1 is best for speed too: a failing hypercall is still a trip to EL2 on each context switch, and patching out the `hvc` as well would remove it.
- **[V]** Vtimer/GIC in QEMU: without the platform vGIC every timer tick exits (`HV_EXIT_REASON_VTIMER_ACTIVATED`) and is re-masked by hand (`hvf_sync_vtimer`).
  With `kernel-irqchip=on` it uses `hv_gic_create`, macOS 15+, before any vCPU. `master` hardcodes `virt` bases 0x08000000/0x080A0000, so upstream `vmapple` cannot use it;
  Ambrosia's QEMU puts it at vmapple's bases and runs `-accel hvf,kernel-irqchip=on` **[V*]**.
- **[V*]** Apple has a built-in MSI region: `hv_gic_config_set_msi_region_base`, `hv_gic_config_set_msi_interrupt_range`, `hv_gic_send_msi` (macOS 15+).
- **[V]** IPA size from `hv_vm_config_get_max_ipa_size`, PARange clamped to match. MIDR hardcoded (Apple, part 0). EL2 off for this machine. SCTLR reset 0x30100180 | 0x00800000.
  `CNTFRQ_EL0` is the host's own; the device tree must agree.
- **[V*]** Guest pages 16K (`__ARM_16K_PG__`), 4K mixed. HVF's default IPA granule is 16K; the 4K option (macOS 26) costs double-digit percent on compiles, so keep 16K (patchew 20260309214906).
- **[V*]** PSCI only over `hvc #0`: CPU_ON, CPU_OFF, SYSTEM_OFF, SYSTEM_RESET. No TSO, so no Rosetta (Graf, KVM Forum 2023).
- **[V*]** GPU path on public HVF hit `msr S3_6_C15_C8_3` (undefined instruction panic); headless never reaches it (nixidae#1168).
- **[V*]** The kernel's two-VM counter is named `hv_apple_isa_vm_quota` (khronokernel.com, 2023). **[I]** From the name, it may count only private-ISA VMs. Either way Apple's licence limits macOS guests to two per Mac.

## 4. Published boot times
| Setup | Time to SSH | |
|---|---|---|
| Ambrosia + QEMU HVF, 12.6 to 27.2.1, 4 CPU, 8 GiB | 10-25 s | **[V*]** |
| nixidae QEMU HVF, AVPBooter+iBoot, M5 Pro, host 27.0.1 | 14.8.7 ~14 s; 26.6.2 25 s; 15.7.7 48 s (gfx on: 41 s) | **[V*]** |
| aquarat KVM, macOS 26, M1 Max | 13-24 s; ~17 s with or without GPU | **[V*]** |
| omvm KVM, 26.4, M1 Max | ~25 s | **[V*]** |
| QEMU `master` / Graf's talk | none given | **[V]** docs, **[V*]** slides |

All are stock (sealed, untrimmed) installs. None is comparable with a trimmed launchd set.

## 5. Minimal device list for our own VMM
All **[I]**, from the sources above, assuming the *host* parses the boot objects and enters XNU directly on public HVF.

**(a) Kernel serial output**
- RAM; `hv_gic` at the bases named in the device tree (vtimer is delivered by it); PL011 (TX, FR, IRQ optional); PSCI over HVC.
- PAC: patch the spins, five keys on every CPU (at CPU_ON the VMM can set them with `hv_vcpu_set_sys_reg`; no reset-vector stub needed).
- ISV=0 load/store decoder. Absorb 0x004ffff8. Unknown SMCCC returns -1.
- Data, not devices: device tree from the guest's own template (cpus, timebase, arm-io, chosen incl. random-seed, memory-map), boot_args, trust cache, kernel collection.
- Not needed: AVPBooter, bdif, config block, AES, gfx, GPIO, pvpanic, PCIe, aux disk.

**(b) Root filesystem on virtio-blk** (adds)
- PCIe ECAM + one 32-bit MMIO window; MSI via GICv2m-compatible frame (TYPER bit 31). `hv_gic`'s own MSI region may do.
- One modern virtio-blk-pci 106b:1a00, subsystem 0x1100, type id 1, barrier command 0x10000, vendor capability `cfg_type` 9, ascending capabilities.
- AES engine (AES-256-CBC) for 26+. avp-rtc (one 64-bit counter + ID).
- chosen: boot-uuid, apfs-preboot-uuid, system-volume-auth-blob (root hash), root-snapshot-name, NVRAM image, LocalPolicy fields.
- Aux disk: its NVRAM must be read by the loader; whether the running OS needs the device is unknown.
- Shortcut: `rd=md0` RAM disk root needs no PCIe, blk or AES. Good first milestone, and the likely shape of a recovery-style image.

**(c) vsock** (adds)
- Standard virtio-vsock on PCI; macOS binds `AppleVirtIOSocket`. Presumably stock IDs 1af4:1053.
- Fallback with a known-good stock QEMU device: virtio-serial, binds `AppleVirtIOConsole`, appears as `/dev/cu.*` **[V*]**.
- Network, if wanted: virtio-net **without** control queue.

## Not read
- ambrosia issue #2 and 0xJacky/vphone-cli PR #5 ("SIP-free Hypervisor.framework VMM ... XNU ... SMP", title only): fetch service limit on github.com, two tries each. The second looks like the closest thing to an own VMM; worth another try.
- patchew mboxes by command line (host not allowed there); read as pages instead, so I have no raw diffs. pac_asm.h mirror (cs.iossec.tech) turned the fetch away.

## Open questions only a test on a Mac can answer
- Does a host-side loader with public HVF reach `serial=3` output on macOS 26.7.2 / M5 Max? (Ambrosia's tested host models are not stated; nixidae used M5 Pro with host 27.0.1.)
- Time split: kernel entry to launchd, launchd to our agent. Nobody has published it.
- Is `hv_gic`'s MSI frame accepted by macOS's MSI driver, or must GICv2m be emulated?
- Does XNU accept a device tree without gfx, GPIO, pvpanic, aux and AES nodes, by version?
- Does SME exposed by HVF on M4/M5 upset guests other than 14.6.1?
- Do public-ISA VMs count against the kernel's VM quota?

## What this means for boot time
- **[I]** Firmware can go to nearly zero: about 27.5 MB of input and one ~80 MB kernel image, prepared on the host and even cached prepatched per image (KASLR slide, seed and keys fresh each start).
  Our Intel case spends ~19 s there; the arm64 equivalent has no such floor.
- **[I]** What is left is XNU device matching plus launchd and userspace. The 10-25 s figures are stock installs, so the 3 s target now depends on trimming userspace, not on the VMM.
- **[I]** Fewer device-tree nodes = fewer drivers to match and wait for. Dropping gfx alone did not change ~17 s on KVM **[V*]**, so do not expect it to be the big win.
- **[I]** Use the in-kernel GIC, 16K granule, no per-switch PAC hypercalls.
- Recommended order: run Ambrosia + its QEMU as is on a Mac for a baseline with kernel timestamps, then (a), RAM-disk root, (c), (b).
