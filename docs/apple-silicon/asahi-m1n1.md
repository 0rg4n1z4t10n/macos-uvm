# Asahi Linux: how m1n1 starts macOS's kernel, compared with our loader (2026-12-24)

**How far to trust.** All pages were read through WebFetch: a model's extraction, not raw text. **[V]** = the cited page says so by
that extraction; re-read the line before coding on it. **[O]** = read directly in our own code. **[I]** = inferred.
Some m1n1 pages were stored copies from Sept/Oct 2026. The copy of run_guest.py lacks the `--sptm-mode` option that the docs page
(copy of 2026-12-22) describes, so it is older than the docs. GitHub's directory page for `src` refuses fetchers (robots); the file list came from the Makefile.
`src/macho.c` doesn't exist (404): Mach-O loading is in Python. The hypervisor's C files are now in `src/hv/`.

M1 = https://raw.githubusercontent.com/AsahiLinux/m1n1/main/ ; XNU = https://raw.githubusercontent.com/apple-oss-distributions/xnu/xnu-12377.121.6/
AMB = https://raw.githubusercontent.com/steelbrain/ambrosia/master/ (facts only, GPL/LGPL).
Our kernel is macOS 27.3.1 (xnu-13432.61.2). Its source isn't in what I read, so every XNU line below is from the older 12377 tag.

## 0. Main points
- **Nothing in m1n1 shows a wrong step in our placement, slide, boot_args or entry state.** m1n1 boots real-Mac kernels. It mostly reuses what
  iBoot already built (tree, NVRAM, seed, trust cache), so it can't tell us what a tree made from a bare template lacks. Ambrosia can.
- **Don't copy m1n1's order in memory.** It puts the device tree below the kernel. AMB docs/internals/replacing-iboot.md: on 14.6.1 and
  26.6.2 a tree below the collection can't be read, and on 26.6.2+ a trust cache above it panics. Ours (trust cache below, tree above) is right.
- **Best candidate for a silent stop: `AppleARMSMP.cpp` waits with no timeout** for `IOPlatformExpert`, the interrupt controller, `IOPMGR` and
  each CPU's nub, even with one CPU. Our rig doesn't break on that wait, so it can't name it. Not shown to be our stop: I had no log of the current stop.
- **We run half blind.** On a RELEASE kernel `kprintf` never reaches the serial port, whatever the boot arguments.

## 1. Step by step
| Step | m1n1 | Ours [O] | Could it stop the boot? |
|---|---|---|---|
| Read the kernel | `macho.py` `load_info`, `prepare_image`: every LC_SEGMENT_64 at `vmaddr - vmin`, tail zeroed, entry = pc in LC_UNIXTHREAD; `load_fileset` only for names [V] | `place_kernel`: same; fixups left to the kernel | No |
| Slide | By placement only. `_write_boot_args`: `virt_base = 0xfffffe0010000000 + (phys_base & (32 MiB - 1))` [V] | By placement; random multiple of 32 MB; same congruence | No |
| Physical layout | `load_raw`: 32 MiB gap, tree, trust cache, kernel, SEPFW, preoslog, boot_args, free memory [V] | trust cache, kernel, tree, boot_args, RAM disk, free memory | No. XNU arm_vm_init.c maps "Device Tree (if not locked down), RAM Disk (if present), bootArgs" after `end_kern` [V] |
| Memory below the kernel | Freed by the kernel: `arm_vm_prot_finalize` calls `ml_static_mfree(phystokv(gPhysBase), segLOWEST - gVirtBase)` [V] | Only the rig's jump stub is there | No |
| boot_args | `tgtypes.py`: r1/r2/r3 differ only in cmdline 256/608/1024; r3 is 1152 bytes [V] | Revision 3, version 2, same offsets | No |
| memSize / actual | `mem_size` = up to top of iBoot's usable memory; `mem_size_actual` left as iBoot set it [V] | RAM minus 16 MB / full RAM | No |
| topOfKernelData | end of the boot_args page [V] | end of RAM disk, page aligned | No |
| Video | iBoot's real framebuffer kept; `set_bootargs`: `video.display` = 0 with `-v`, else 1 [V] | all zero | Yes without `-noprogress`: `PE_init_iokit` shrinks an offset in a `while` loop based on screen size [V]. Fixed already |
| Machine type, bootFlags | left as iBoot set them [V] | 0 | Unlikely [I] |
| memory-map | rewrites `SEPFW`, `TrustCache`, `DeviceTree`, `BootArgs`, `preoslog`, `Kernel_mach__header`; the M4/M5 path also `BootKC_entry`, `BootKC_virt`, `slide`, SPTM/TXM [V] | `TrustCache`, `DeviceTree`, `BootArgs`, `RAMDisk`; **every other 16-byte entry set to all ones, `BootKC-*` included** | Unknown on 27. arm_vm_init.c in 12377 doesn't use BootKC [V]. Ambrosia fills the BootKC entries "as iBoot does" [V] |
| Trust cache | copies iBoot's blob unchanged [V] | builds the header {1, 8} plus one module | No sign of it; a wrong one shows as a panic or as launchd refused [I] |
| Device tree edits | `setup_adt`: product names, `defaults/serial-device` = uart0's phandle, removes debug-port nodes; without SMP removes CPUs whose `state` isn't `running`; removes `__OS_LOG` segments [V] | fills the template; removes `gfx`, `iosurface-mapper`, `avp-ctrr`; `--minimal-tree` removes every arm-io node that has `compatible` and `reg`, except gic, pl011, pl031 | **Yes, minimal tree (used by the rig).** See 2.1, 2.2 |
| CPU nodes | as above | drops extra nodes by position; never sets or checks `state` | Only if the template lacks it: XNU panics "unable to retrieve state for cpu" [V]. We get past that point |
| pram / panic log | untouched [V] | `pram` reg + size 0x1fc000 at top of RAM | No. pe_init.c `check_for_panic_log`: maps and clears it [V] |
| RAM disk | never uses one | `RAMDisk`, `rd=md0` | No: `IOFindBSDRoot` does `mdevadd(-1, ml_static_ptovirt(base) >> 12, size >> 12, 0)`, then roots from md0 [V] |
| NVRAM | iBoot's, untouched. kboot.c reads `/arm-io/spi1/spinor/anvram`, for Linux [V] | empty V3 store in `/chosen` | No. Header matches IONVRAMV3Handler.cpp: name `NVV3`, version byte 1, size = image length [V] |
| Random seed | iBoot's; kboot.c reuses it for Linux [V] | 256 random bytes | No |
| Entry state | `hv_enter_guest`: EL1h, x0 = boot_args, SP_EL0/1 = 0; `VBAR_EL12` = 0 [V] | EL1h, DAIF masked, x0, MMU off, FP on | No |
| Other CPUs | catches the PMGR "start CPU" write and enters at RVBAR = `entry & ~0xfff`; `smp.c` has the per-chip offsets [V] | PSCI CPU_ON; keys set before entry | No. XNU VMAPPLE passes its reset vector to `enableCPUCore` [V]. Test 1 CPU first |
| PAC keys | real EL2: sets `VMKEYLO/HI_EL2`, `APSTS_EL12` = 1; the guest owns its keys [V] | `hvc #1` answered by us, or `nop` | Watch: AMB says 27.3 "hangs as launchd starts" when CPUs hold different keys [V]. Ours sets the same ones on every CPU |
| Apple-only registers | `hv_exc.c`: ACTLR to the EL12 copy; PMCR0, MDSCR, IPI_SR shadowed; CYC_OVRD read through; `s3_5_c15_c10_1` reads 0; python side shadows VMSA_LOCK and debug registers, drops ACC_CFG/ACC_OVRD writes; unknown ones stop in the shell [V] | reads 0, drops writes, counts them | Only if the kernel reads back what it wrote or polls a bit [I]. No such register touched before the platform driver (our notes) |
| Timers, FIQ | `hv_exc_fiq`, `hv_update_fiq`: guest CNTV/CNTP by `HCR_EL2.VF` and `VM_TMR_FIQ_ENA_EL2`; IPIs by `IPI_SR` [V] | hv_gic, PPI 27 | Open: is it Group 0, so FIQ? `sleh_fiq` reads `ICC_IAR0_EL1` [V] |
| Idle | `CYC_OVRD` WFI mode 0 for guests; hardware does it [V] | **sleeps 200 µs on every trapped WFI and WFE** | No, but costs time: spin locks and delays use WFE [I]. QEMU's hvf.c sleeps for WFI only (`WFX_IS_WFE`, bit 0) |
| SPRR, GXF, AMX | on for real Macs; M4+ needs SPTM/TXM, real or emulated [V] | not offered | No. VMAPPLE has no SPTM in 12377 (kernel-entry.md) |

## 2. What could stop us now
1. **[V] Waits with no timeout, iokit/Kernel/arm/AppleARMSMP.cpp `cpu_boot_thread`, `register_aic_handlers`:** `waitForMatchingService(matching, UINT64_MAX)`
   for `IOPlatformExpert`, for `IOPMGR` and for each CPU nub, plus `waitForChildController()`. A CPU without interrupts panics:
   "Error finding interrupts for CPU %d". "All CPUs initialised" is published only after them. **[I]** If the node whose driver provides `IOPMGR`
   has a `reg`, our minimal tree deleted it. I found no source that says which node or kext that is on VMAPPLE.
2. **[V] `avp-sealed-registers`:** no access is ever made to it, yet 27.0.1 never answers SSH without its node (AMB docs/machine.md). [O] Our minimal tree deletes it.
3. **[V] The clock:** `IOKitInitializeTime` waits 30 s for `IORTC` (IOStartIOKit.cpp). Ambrosia keeps **one** RTC node: `avp-rtc` if its device exists
   (removing `pl031-rtc`), else `pl031-rtc`. [O] Our full tree keeps both; the minimal tree keeps pl031 only. [I] In a 100 s rig run a 30 s wait looks like a stop.
4. **[V] Under plain emulation some device reads abort:** avp-rtc's ID register and avp-ctrr do if no device is there; the DMA doorbell write at 0x004ffff8
   panics the kernel (AMB docs/machine.md). So the rig needs the nodes removed or stub devices added; under Hypervisor.framework our monitor answers them.
5. **[V] Root search:** `IOFindBSDRoot` waits up to 30 s for `IOBSD`, then for the device in 60 s rounds. "Still waiting for root device" is **not printed**
   on macOS arm64, so a stop there is silent; it calls `IOSetRecoveryBoot` instead.
6. **[V] AES:** macOS 26 sends an AES-256-CBC command while mounting the root volume and hangs if it fails (AMB machine.md). [I] May not apply to the RAM disk.

## 3. How m1n1 watches macOS, and what we can copy cheaply
| m1n1 | For us | Cost |
|---|---|---|
| Symbols: `macho.py` `add_symbols` moves each KDK symbol from the dSYM segment to the segment of the same name in the collection's `com.apple.kernel` entry [V] | Same in `write_symbols`; we only have exported names. The KDK must have the kernel's UUID | Small |
| Panics: break on `_panic_trap_to_debugger`; `xnutools.py` fills the format string from the va_list in x1, 8-byte slots. Trap `0xe7ffdeff`: DebuggerState pointer in x25, panic string at 0x18, args at 0x20 [V] | Format IOLog/printf arguments too: Apple's arm64 passes variadic arguments on the stack, so at entry they start at `[sp]` [I] | Small |
| `set_logfile`, os_log on the vUART [V] | pe_kprintf.c: in RELEASE `kprintf` goes only to os_log, never to serial [V]. Break on `kprintf` | Tiny |
| Boot arguments in the docs: `debug=0x14e serial=3 apcie=0xfffffffe -enable-kprintf-spam wdt=-1 clpc=0` [V] | `-enable_kprintf_spam` (underscores in XNU) works only in DEVELOPMENT kernels [V], so the docs' spelling does nothing. `debug=` counts only with `/chosen debug-enabled` [V] | None |
| `run_guest.py -d`: `/chosen debug-enabled = 1` [V] | Same, test runs only | One line |
| Development collection: `kmutil create -zn boot -a arm64e -B … -V development -k kernel.development.<soc> …` (docs) [V] | A `kernel.development.vmapple` collection built on a hosted Mac, if that KDK has one [I] | Medium |
| Device trace: stage-2 hooks, `EVT_MMIOTRACE` with pc, address, data, width; addresses turned into tree names [V] | Monitor: log the first use of each (pc, address, direction) with the arm-io node's name. QEMU: `-trace memory_region_ops_*` | Small |
| Register trace: `handle_msr` prints Skip/Shadow/Pass with the value [V] | Print the written value, return the last written one instead of 0 | Small |
| Breakpoints: 5 hardware, 4 watchpoints, `MDSCR_EL1.SS` + `SPSR.SS`; `bt()` strips PAC with a mask from T1SZ [V] | gdb stub already does it in the rig. In the monitor: `hv_vcpu_set_trap_debug_exceptions` (as in QEMU's hvf.c) | Medium |
| `patch_exception_handling`: vector slots replaced by `hvc #n` to log every kernel exception, then go on [V] | Works in the monitor: `hvc #1` and up exit to us (kernel-entry.md 3), and we may patch guest memory | Small |
| `hv_wdt.c`: reports a stalled guest after 1 s with per-CPU breadcrumbs [V] | Our sampler: same pc region for 2 s, print a backtrace of all CPUs | Small |

## 4. Licences (SPDX line in each file, as extracted; README names MIT for the project)
- **MIT:** proxyclient/tools/run_guest.py, proxyclient/m1n1/macho.py, src/smp.c, src/start.S, src/kboot.c, src/hv/hv.c, hv_exc.c, hv_asm.S, hv_vuart.c.
- **GPL-2.0-or-later:** proxyclient/m1n1/hv/__init__.py, tgtypes.py, xnutools.py, adt.py, trace/__init__.py; src/chickens.c, src/hv/hv_vm.c, hv_wdt.c, hv_virtio.c.
- **GPL-2.0-or-later OR BSD-2-Clause:** src/adt.c.
- So take only facts from the loader (`load_raw`, `setup_adt`) and the panic decoder and write our own; `add_symbols` in macho.py is MIT and may be copied with its notice.

## 5. Recommended changes, ranked
1. **Rig: stop on `IOService::waitForMatchingService`/`waitForService`, `kprintf`, and print the formatted arguments.** Names the wait instead of guessing. Evidence: 2.1, 2.5, pe_kprintf.c.
2. **Minimal tree: remove by a list of names, not "everything with a reg".** Keep `avp-sealed-registers` and anything that isn't a known unemulated device; log each removed node's name and `compatible`. Evidence: 2.1, 2.2.
3. **Exactly one RTC node, with a device behind it.** Rig: pl031. Monitor: avp-rtc (already answered at 0x30240000), remove `pl031-rtc`. Evidence: 2.3.
4. **Fill `BootKC-*` as Ambrosia lists them** (tree.rs: `-ro`, `-rw`, `-le` real ranges; `-rx`, `-rs`, `-bx` empty; `-entry`, `-virt` address with size 0; `-rm`, `-exception` all ones). Evidence: Ambrosia and m1n1's M4 path both write BootKC entries. Weak: no 27 source.
5. **Test runs: `/chosen debug-enabled` = 1 with `debug=0x14e`,** never in the product. Evidence: pe_init.c, run_guest.py `-d`.
6. **KDK symbols by segment name,** when a KDK with this kernel's UUID exists. Evidence: macho.py.
7. **Monitor: WFE returns at once; WFI waits for the timer or an interrupt, not a fixed 200 µs.** Saves time rather than fixing the stop. Evidence: QEMU hvf.c.
8. **Monitor: remember writes to unknown registers and return them; print the value.** Evidence: m1n1's shadow set. PSCI_FEATURES (0x8400000a) should return -1 for calls we don't have: today it says yes to everything [O].
9. **Leave alone:** order in memory, slide, boot_args, entry state, seed, NVRAM header.

## Open questions only a test on a Mac can answer
- Which wait the 27.3.1 kernel is in now, and which node's driver publishes `IOPMGR` (compare a full-tree run with a minimal-tree run).
- Whether 27.3.1 reads the BootKC entries, and whether a restore boot wants `avp-ctrr` (Ambrosia keeps it only for restore boots).
- Whether hv_gic delivers PPI 27 as FIQ, and whether trapped WFE reaches the monitor at all.

## What this means for boot time
- m1n1 is a debugging tool and publishes no boot times in the pages I read. It gives no shortcut to 3 s.
- Time at stake in this list: one missing clock costs 30 s; a missing IOBSD 30 s; each trapped idle or lock wait up to 0.2 ms; serial text two or more exits per character.
