# From the kernel banner to process 1: where the time goes

Source: XNU tag `xnu-11417.140.69` (macOS 15), x86_64. Paths below are relative to that tree; `file:line` was read, not built.
Guest: macOS 15.8.3 recovery in uvm-vmm, 4 vCPUs, on a GitHub Intel runner (nested virtualization).
Logs: branch `vmm-logs/51470727310-live`: `serial-pid1.log` (run 028, 4 GB, the reference), `serial-pid1-a.log`, `serial-pid1-b.log`, `serial-mem2g-a.log` (2 GB), `serial-serial1-a.log`.

Labels: **measured** = read off those logs. **source** = follows from the code. **estimate** = arithmetic on the two. **guess** = not verified.
Each configuration has one to three boots, and 4 GB runs differ by up to 0.6 s, so treat differences below that as noise.

## Summary

| Banner to `load_init_program` | Time | Share |
|---|---|---|
| Whole stretch, 4 GB (028 / pid1-a / pid1-b) | 8.64 / 8.11 / 8.72 s | |
| Same, 2 GB (mem2g-a) | 4.73 s | 3.4 to 4.0 s less |
| First touch of RAM above 4 GiB (4 GB runs only) | about 3.3 s | 40% |
| Serial console, 20,500 bytes at 131 µs each | 2.3 to 2.7 s, partly parallel to other work | 30% |
| Everything else | about 2.5 s | 30% |

There is no calibration loop, self test or sleep of a millisecond or more on the normal path (section 1.3). The two big items are both host-side costs per page and per byte, so they can be fixed in the VMM or with boot arguments, before any kernel build.

### Why 4 GB is slow

- The guest's RAM is host memory that nobody has touched (`valloc` plus one `hv_vm_map`, `vmm/hv/src/lib/vmm/vmm_mem.c`). The first access to each 4 KB page costs an EPT fault, about **120 µs** here: 14,200 pages of `vm_page` structs in 1.75 s, 10,700 pages of pmap tables in 1.36 s.
- XNU takes its page structs from the top of RAM and hands out the highest free pages first ("highest memory is used first", `osfmk/vm/vm_page.h:1451`; full clumps go to the head of the queue, `osfmk/vm/vm_page_internal.h:305`).
- With 4 GB the top 1 GB sits above 4 GiB (3 GB low-memory limit, `vmm/hv/src/lib/vmm/vmm_api.c:106`). At 2 GB the same code runs in milliseconds, and process 1's shell is ready 4.6 to 6.0 s earlier:

| Stage | 4 GB (028) | 2 GB | Expected if only the page count mattered |
|---|---|---|---|
| `pmap_startup` | 1.746 s | 0.021 s | 0.87 s |
| `pmap_init` tables | 1.358 s | 0.010 s | about 0.5 s |

The inference is that edk2 and boot.efi had already touched the top of RAM in the 2 GB guest and never touch memory above 4 GiB. It fits all logs but was not tested directly. The page work itself is cheap: about 40 ns per page.

## Profile, 2026-12-24

`UVM_VMM_PROF` samples every vCPU; `vmm/tools/kprof.py` names the functions with the kernel debug kit. One 4 GB boot, banner at 16.6 s, shell at 32.0 s (branch `vmm-logs/51491198646-kernel`, `prof-4g.txt`): 15.4 s of wall time, 27.0 s of vCPU time that is not idle.

| Time from VMM start | What vCPU 0 is doing |
|---|---|
| 16.6 to 18.0 | `pmap_startup`: first touch of the `vm_page` array |
| 18.0 to 19.5 | `__bzero` in `kmem_alloc_guard_internal`: first touch of `pmap_init`'s tables |
| 19.5 to 20.3 | Kext property lists: `OSUnserializeXMLparse`, `readStartupExtensions` |
| 20.3 to 21.6 | Serial console, nearly all of it `AcpiOsVprintf` in AppleACPIPlatform's start |
| 21.6 to 22.3 | PCI and AHCI start; `mp_rendezvous_action` holds the other vCPUs |
| 22.3 to 23.3 | `bsd_bufferinit` (0.7 s) and `m_clalloc`: first touch again |
| 23.9 to 24.9 | `vm_free_delayed_pages`: gives back the page structs of the 1 GB hole under 4 GiB, one 4 KB page and one interrupt to every other CPU at a time |
| 25.2 to 25.7 | Serial console, from `writev` |
| 25.7 to 27.0 | Reads of LZVN-compressed files. Recovery's 773 MB dyld shared cache is stored compressed (`ls -lO`) |
| 29.7 to 31.2 | 85% idle, waiting for single disk reads |

| Cost | vCPU time |
|---|---|
| First touch of pages | 6.7 s |
| Serial output, 30,244 bytes and two exits each | 4.8 s |
| LAPIC timer, 14,700 settings and 3 to 4 exits each | 3.7 s |
| Decompression | 2.5 s |
| Interrupts between processors, 5,500 | 2.0 s |
| Lock waiting | about 2 s |
| `mp_rendezvous_action` | 1.3 s |
| `pmap_flush_tlbs` | 0.7 s |

## 1. Stages

Times are seconds. "4 GB" is run 028 and "2 GB" is mem2g-a, both from the banner. A stage's lines come from several threads after matching starts, so later stages overlap.

### 1.1 Before the banner

| Function | What it does | Scales with | Cost |
|---|---|---|---|
| boot.efi (not the kernel) | Reads `BootKernelExtensions.kc`; the kernel collection reserves 203,943,936 bytes | Size of the collection | **8.06 s measured** (10.762 to 18.826) |
| `vstart` `osfmk/i386/i386_init.c:692` | Early serial, slides and rebases the kernel collection for KASLR (:619-669), `PE_init_platform` | Fixups in all prelinked kexts | The whole block, "End of efiboot" to "PMAP: PCID enabled", is 97 ms measured |
| `Idle_PTs_init` :387 | Zeroes 500 pages of page tables (`NKPT`, `osfmk/i386/pmap.h:229`), random physmap slide | Fixed, 2 MB | in the 97 ms |
| `i386_init` :839 | `tsc_init` (`osfmk/i386/tsc.c:139`), sorts the STARTUP table, parses `serial` :924, `maxmem` :953, `cpus` :961, `himemory_mode` :970; `i386_vm_init` :997 turns the EFI map into regions | EFI map entries | in the 97 ms |
| `pmap_bootstrap` `osfmk/x86_64/pmap.c:482` | Kernel pmap, PCID (line at :537) | Fixed | in the 97 ms |

`tsc_init` returns at once because the VMM supplies CPUID leaf 0x40000010; there is no timing loop.

### 1.2 Banner to process 1

The order below is `kernel_bootstrap` (`osfmk/kern/startup.c:481`), then `kernel_bootstrap_thread`, then `bsd_init`.

| # | Function | What it does | Log bracket | Scales with | 4 GB | 2 GB |
|---|---|---|---|---|---|---|
| 1 | `vm_page_bootstrap` `osfmk/vm/vm_resident.c:1862` | Page hash (1M buckets, 4 MB) and locks | banner → "delaying init/free" | RAM | 0.17 | 0.07 |
| 2 | `pmap_startup` `vm_resident.c:2321` | Steals 56 bytes per page (56 MB at 4 GB), initialises and frees each `vm_page` | "delaying init/free" → "init/release time" | RAM × first touch | **1.75** | 0.02 |
| 3 | Rest of `vm_page_bootstrap`, zones, `vm_map_init`, `kmem_init` | | → "kext submap" (`osfmk/kern/kext_alloc.c:122`) | little | 0.05 | 0.04 |
| 4 | `pmap_init` `pmap.c:803`, called from `osfmk/vm/vm_kern.c:4200` | Allocates and zeroes 32 + ~1 bytes per page of `[0, avail_end)`, **PCI hole included**: 1.31M entries, 42 MB at 4 GB | "kext submap" → `"vm_compressor_mode"` (`osfmk/vm/vm_fault.c:350`) | Highest physical address × first touch | **1.36** | 0.01 |
| 5 | Zones, `OSLOG` queues (:510), `console_init` :542, scheduler, `mac_policy_init` :552 | os_log buffers take about 77 ms of it | → "mig_table_max_displ" (`osfmk/kern/ipc_kobject.c:293`) | log buffer sizes | 0.14 | 0.06 |
| 6 | IPC, `machine_init` :568, tasks and threads, `SYSCTL` :749, `PE_init_iokit` :765 | Parses all of `__PRELINK_INFO` as XML (`libsa/bootstrap.cpp:249`), one `OSKext` per bundle, loads component and `com.apple.kec.*` kexts (:572, :608; corecrypto's power-on test runs here), builds the IOKit catalogue, starts matching | "mig_table_max" → first "ACPI:" line; **one** log line in between | Kext count and plist size | **1.06** | 0.83 |
| 7 | `mac_policy_initmach` :795 → `loadSecurityExtensions` `bootstrap.cpp:505` | AppleImage4, AMFI, Sandbox, Quarantine, AppleCredentialManager, AppleKeyStore, AppleSSE, CoreAnalytics | ACPI → "ASP: initializing" | **Serial bytes**: 114 lines, 9,027 bytes, 80 lines from AppleCredentialManager alone | **1.32** | 1.61 |
| 8 | Trust cache :827, `machine_lockdown` :851, ACPI CPUs, IOAPIC, other CPUs | | → "Copyright (c)" (`bsd/kern/bsd_init.c:508`) | CPU count, serial | 0.26 | 0.29 |
| 9 | `bsd_init`, first part | MAC policies; AHCI attach on other threads | → "MAC Framework" | device count, serial (3,090 bytes) | 0.69 (0.02 in pid1-a) | 0.02 |
| 10 | `bsd_bufferinit` :689 | 16,384 + 10,240 `struct buf`, zeroed | → "using … buffer headers" | RAM up to a cap, first touch | 0.28 to 0.6 | 0.02 |
| 11 | `IOKitInitializeTime` :695, `vfsinit` :699 | Waits for the clock and NVRAM drivers | → "mcache:" | driver start | 0.05 | 0.06 |
| 12 | `mbinit` :715, `dlil_init` :755, domains, skywalk :769 | Network pool and threads | → "dlil_init" | little | 0.12 | 0.03 |
| 13 | Rest: compression kexts, ASP, gif :821 | | → "rooting via boot-uuid" | serial | 0.35 | 0.27 |
| 14 | `IOFindBSDRoot` `iokit/bsddev/IOKitBSDInit.cpp:725-` | Waits for the boot volume. APFS scans the container's checkpoints: 149 ms | → "Got boot device" | disk latency | 0.40 | 1.08 |
| 15 | `vfs_mountroot` `bsd/vfs/vfs_subr.c:1202` | Tries every file system in turn: HFS fails first (50 ms), then APFS scans the checkpoints a second time (167 ms) | → "load_init_program" | disk latency, serial | 0.57 | 0.33 |
| | **Total to `load_init_program`** | | | | **8.64** | **4.73** |

After that:

| Stage | 4 GB (028) | 2 GB | Notes |
|---|---|---|---|
| `load_init_program` (`bsd/kern/kern_exec.c:7261`) → "ignite() returned" | 1.05 | 0.42 | libignition runs in dyld, not in XNU; it prints 42 lines (0.34 s) |
| → our process 1's first line | 4.15 | 2.61 | dyld maps the shared cache, AMFI checks signatures. bash, not the kernel |

Not split yet: stage 6. `startup_debug=1` (`startup.c:219`) with `debug=0x8` prints each STARTUP step on a RELEASE kernel; the prints cost serial time, so read differences, not totals. `bootprofile_*` (`osfmk/kern/bootprofile.c:90`) and the VMM's own profiler (`uvm_prof.c`) are the alternatives.

### 1.3 Fixed waits: what was looked for

| Suspect | Finding |
|---|---|
| TSC, bus and timer calibration | None. Values come from the VMM's CPUID leaf |
| Kernel self tests (POST) | Compiled only with `CONFIG_XNUPOST` (`startup.c:854`), which only DEVELOPMENT and DEBUG kernels have (`config/MASTER.x86_64:21-22`) |
| corecrypto's FIPS test | In Apple's closed kext, inside stage 6. 50 to 150 ms is a **guess** |
| Entropy and PRNG | No wait. Seeds come from `/chosen/random-seed`; a wrong seed size panics (`osfmk/prng/prng_random.c:125`) |
| Starting other CPUs | INIT, 100 µs, SIPI, then a poll every 100 µs (`osfmk/i386/mp_native.c:72`). The TSC sync step is skipped under a VMM (`osfmk/i386/mp.c:233`). A CPU that never answers costs seconds |
| `ml_wait_max_cpus` (`osfmk/i386/machine_routines.c:857`) | Event wait for the ACPI CPU driver, no timeout: hangs without that kext |
| `IOKitInitializeTime` | Up to **30 s each** for `IORTC` and `IONVRAM` (`iokit/Kernel/IOStartIOKit.cpp:81,84`). Instant with both drivers |
| Root device | 5 s sleep only after a failed mount (`IOKitBSDInit.cpp:716`); `waitQuiet` only with `io=` debug flags (:882, :999) |
| Network start | Event waits only |
| Cache attribute setup, `pat_init` (`osfmk/i386/mtrr.c:693`) | Two WBINVD per CPU unless PAT entry 6 is already write-combining. The VMM could preset it; small |

## 2. Boot arguments

"RELEASE" means the shipping kernel honours it.

### 2.1 Worth trying, in this order

| Argument | Parsed at | Effect | Expected saving | Side effects |
|---|---|---|---|---|
| `maxmem=3072` | `i386_init.c:953`, `i386_vm_init.c:737` | Drops the RAM above 4 GiB. Same as `MEM=3G` in the VMM | **about 3 s** of a 4 GB boot (estimate from the 2 GB run) | 1 GB less RAM |
| `delay_above_gb=3` | `vm_resident.c:2426` | Puts off page setup for everything above 3 GiB. The default is 8, which never applies to us. XNU finishes the job on a spare thread after `bsd_init` (`startup.c:904`) | **about 2 s**, keeping 4 GB (estimate, **untested**): a quarter of stage 2 and most of stages 4 and 10 | Memory is first touched later, under user space. 1 and 2 are raised to 3 (:2437) |
| `serial=0` | `i386_init.c:924` | No serial output at all, from the kernel or `/dev/console` | **about 2 s** to `load_init_program`, plus about 0.3 s of ignition output (estimate) | The serial shell and our `UVM-` markers go too, so it needs the vsock channel. Read the kernel log with `dmesg`. Add `panic_io_port=` or `pvpanic_io_port=` (`osfmk/i386/panic_notify.c:54,63`) so the VMM still notices a panic |
| `serial=0x13` | `osfmk/console/serial_protos.h`, `iokit/Kernel/IOLib.cpp:1490` | Keeps the serial shell, drops `IOLog` text; `printf` text stays | Part of the above. Not split by source; **guess** 1 s | IOLog lines only in the log buffer |
| `nbuf=1024` | `bsd/kern/bsd_init.c:1216` | 2,048 buffer headers instead of 26,624 (`bsd/dev/unix_startup.c:113`) | 0.25 s at 4 GB; nothing once first touch is fixed | Smaller HFS metadata cache; APFS mostly unaffected (**guess**) |
| `vm_compressor=2` | `vm_fault.c:325` | Compression without swap files | None before process 1; avoids disk writes later | Out-of-memory kills come sooner |

Points on the console:

- Bit values: 1 output, 2 input, 4 drain, 8 base TTY, 0x10 no IOLog.
- `serial=1` was **measured** to save nothing (8.82 s): bit 1 is the output.
- `serial=2` is input only.
- Kernel `printf` and `/dev/console` share one output routine (`osfmk/console/serial_console.c:122`), so no value keeps the shell on `/dev/console` and silences `printf`.
- With neither serial nor framebuffer, output goes nowhere and costs no exits. The "No video - forcing serial mode" branch (`osfmk/console/video_console.c:2855`) does nothing when serial output is off.
- `-v`, `-q` and `quiet` are not read by XNU; `-v` matters to boot.efi.

### 2.2 Small, conditional or slower

| Argument | Parsed at | Verdict |
|---|---|---|
| `cpus=` | `i386_init.c:961` | Fewer CPUs start slightly faster (milliseconds) and lose parallel matching. Leave at 4 |
| `himemory_mode=0` | `i386_init.c:970` | Hands out low pages first. Could replace part of `delay_above_gb`; page structs still come from the top |
| `max_valid_dma_addr=` (MB) | `i386_vm_init.c:792` | Lowers the floor for `delay_above_gb`; more DMA then goes through bounce pages |
| `x2apic=` | `osfmk/i386/lapic_native.c:398` | On by itself if CPUID offers it. Start the VMM with `-x` instead: MSR access replaces emulated memory access |
| `TSC_deadline_timer=` | `osfmk/i386/rtclock_native.c:173` | Needs the VMM to expose the feature, which it hides today |
| `cwae=`, `cwad=` | `osfmk/i386/cpuid.c:1524,1528` | Turns CPU workarounds on or off; saves no exits |
| `-pmap_pcid_disable`, `-no_shared_cr3` | `osfmk/x86_64/pmap_pcid.c:75`, `pmap.c:587` | Slower |
| `-pmap_smep_disable`, `-pmap_smap_disable` | `pmap.c:336,348` | No measurable gain expected; weaker security |
| `ncl=`, `mbuf_pool=` (MB) | `bsd/dev/unix_startup.c:288-289` | The pool is address space, little of it filled at boot: under 50 ms. `nmbclusters` is not a boot argument |
| `lq_nslots=`, `lq_size_order=`, `msgbuf=` | `libkern/os/log_queue.c:128-129`, `bsd/kern/subr_log.c:841` | Part of the 77 ms os_log step |
| `if_attach_nx=`, `sk_*` | `bsd/net/dlil.c:1527`, `bsd/skywalk/core/skywalk.c:288` | No boot cost seen; can break network drivers |
| `io=` | `iokit/Kernel/IOKitDebug.cpp:50` | Debug flags; can only slow boot |
| `iocthreads=` | `iokit/Kernel/IOService.cpp:498` | Number of matching threads; default is fine |
| `wqsize=` | `osfmk/kern/waitq.c:634` | Table is small |
| `npvhash=` | `pmap.c:520` | Small part of the `pmap_init` tables |
| `zsize=`, `zc_mag_size=`, `zlog=` | `osfmk/kern/zalloc.c:10488,10017,3325` | No gain; `zlog` slows |
| `trace=` | `bsd/kern/kdebug_common.c:47` | Off by default |
| `keepsyms=1` | `libkern/c++/OSKext.cpp:1360` | Keeps the collection's `__LINKEDIT`; without it the kernel frees it page by page, with a message to every CPU for each page, and nothing else starts meanwhile. Being timed (463) |
| `debug=` | `osfmk/kern/debug.c:361` | 0 is fastest. 0x8 turns on `kprintf` over serial |
| `-disable_atm`, `dtrace_dof_mode=0` | `osfmk/atm/atm.c:56`, `bsd/dev/dtrace/dtrace.c:19397` | Tiny |
| `serverperfmode=` | `startup.c:222` | Raises limits; more memory, not less |
| `-x` | `OSKext.cpp:1021` | Safe boot; changes which kexts load. Avoid |

### 2.3 Root device and signing

- `rd=`, `rootdev=` (`IOKitBSDInit.cpp:725-726`) are ignored while `/chosen` has a `boot-uuid` (:744), which boot.efi sets. `rd=md0` is the exception: it roots on a RAM disk passed in `/chosen/memory-map`. Whether APFS and a sealed macOS 15 root accept that on Intel is **not verified**.
- Our own loader could write a `root-matching` property into `/chosen` (:734). That picks the device directly, but APFS still has to scan the container.
- `rp0`, `arp0` (`bsd/kern/imageboot.c:125`) point at disk images; no use here.
- XNU reads `amfi=`, `cs_enforcement_disable` and relatives only in DEVELOPMENT and DEBUG kernels (`bsd/kern/kern_codesigning.c:217-391`). AMFI's kext parses its own, and its source is closed.
- `launchdsuffix=` is DEVELOPMENT only. RELEASE always runs `/sbin/launchd` (`kern_exec.c:7228`).
- Ignition has no switch in XNU. Its console text disappears with `serial=0`.

### 2.4 Not in this kernel

`zone_map_mb`, `-zinfop`, `idlehalt`, `-nopcid`, `quiet`, TSC or bus frequency overrides, a general `bpf` switch, and `iotrace` on RELEASE x86 (`osfmk/kern/iotrace.c:71`).

## 3. Changes for our own kernel

Do the VMM changes first. They need no kernel, and they remove most of the reason for items 2, 3 and 5.

**VMM side (`vmm/hv`)**

- a. Keep guest RAM below 4 GiB, or touch the top ~128 MB and the hot low pages from host threads before starting the vCPUs. Saves up to 3.3 s at 4 GB.
- b. `hv_vcpu_run_until(…, HV_DEADLINE_FOREVER)` instead of `hv_vcpu_run` (`vmx.c:2364`). The current call returns every first-touch fault to user space (`vmx.c:2085`); from memory of Apple's documentation the newer one resolves them in the host kernel. **To verify**; it would help user space as well.
- c. Back RAM with 2 MB host pages (`VM_FLAGS_SUPERPAGE_SIZE_2MB`, one `hv_vm_map` per chunk). XNU as a host supports large EPT mappings; whether Hypervisor.framework passes them through is a **guess**.
- d. Raise the 16-iteration limit on string I/O (`vmm/hv/src/lib/inout.c:175`), needed for item 1.

| # | Change | Where | Gain | What depends on it |
|---|---|---|---|---|
| 1 | **Block console output**: format a line, then one `rep outsb` to a debug port or a shared ring. Today each byte is a status read plus a write, two exits | `pexpert/i386/pe_serial.c:626`; 16-byte chunks in `osfmk/console/serial_console.c:110`; `_cnputs` | About 2 s with all text kept | VMM needs a matching port. Nothing in user space |
| 1b | Cheaper: a new `serial=` bit that mutes `printf` and `IOLog` but keeps `/dev/console` | `osfmk/kern/printf.c`, `IOLib.cpp:1490` | About 2 s | Nothing |
| 2 | **Let page setup be put off from lower down.** The message "delaying init/free of page nums > 0x200000" is the 8 GiB default; the floor is 2 GiB + 1 GiB | `vm_resident.c:2437-2439` | Down to 0.02 s for stage 2 at any RAM size, when most pages wait | `vm_page_grab` already takes put-off pages on demand (:1609). Contiguous and low-memory allocations need enough ready pages |
| 2b | Never finish the put-off pages eagerly | `startup.c:904` | Frees one CPU while process 1 starts | Free-page statistics; pageout targets. More risk than 2 |
| 3 | **Smaller `pmap_init` tables**: skip `KMA_ZERO`, since fresh VM memory is zero, and leave out the PCI hole | `pmap.c:787-795`, `kmem_alloc` in `pmap_init` | Up to 1.3 s at 4 GB; nothing after fix (a) | Pages the firmware used are **not** zero, so only valid for memory known to be fresh |
| 4 | Skip XML parsing for kexts we never load | Better done in the collection than in the kernel: build a small one with `kmutil` | Part of stage 6 (**guess** 0.3 to 0.6 s) **and most of boot.efi's 8 s read** | Section 5 |
| 5 | Fewer buffer headers and a smaller page hash | `unix_startup.c:113`, `vm_resident.c:1862` | 0.3 s at 4 GB | Nothing |
| 6 | Parallel page setup | `vm_resident.c:2321` | About 45 ms per 1M pages once first touch is gone. Not worth it | |
| 7 | Leave out features: `config_dtrace`, `hibernation`, `kperf`, `gif`, `stf`, `bond`, `content_filter`, `mptcp`, `config_audit` | `config/MASTER`, `config/MASTER.x86_64` | Tens of ms each at most (**guess**) | **High risk**: these options change structure layouts and exported symbols that Apple's binary kexts were built against |
| 8 | Fewer mbufs | `unix_startup.c:288` | Under 50 ms | |

A self-built kernel must keep the `11417.140.69` KPI versions, or Apple's kexts won't link.

## 4. PureDarwin

Read at `03eebbd9` (2026-12-23), plus its `xnu-loader` and `kc-tools` repositories.

| | |
|---|---|
| Kernel | xnu-12377.121.6, RELEASE, presented as Darwin 25.5.0 (`src/Kernel/xnu/CMakeLists.txt:4-6`). That is macOS 26's generation, not 15's. corecrypto is replaced by an open version |
| Loader | `xnu-loader`, a UEFI program that reads the kernel collection, `boot-args.txt` and an optional RAM disk, builds `boot_args` and the device tree, and jumps to the kernel's `pstart`. It also has BIOS, Linux and multiboot2 entries |
| Boot arguments | `-v debug=0x218 -nogzalloc_mode keepsyms=1 serial=3 gopconsole=1 gen9_debug=1 pdnouveau=1 csr-active-config=0x23 dtrace_kernel_symbol_mode=1` (`nix/image-contents.nix:1770`); RAM disk images add `rd=md0`. Chosen for debugging, and `gopconsole` is PureDarwin's own |
| Kexts | About 70 (`nix/lib/kc-kexts.nix`). Core: corecrypto, pthread, AMFI and Sandbox (own versions), ACPI, PCI, APIC, storage, NVMe, file systems. No AppleImage4, CoreTrust or AppleKeyStore |
| User space | Minimal image: 320 MB root plus 60 MB ESP, with launchd, zsh, toybox and CoreFoundation. RAM disk image: 128 MB, ext4 |

**Applies to us**

- `src/devtree.c:1168-1975` lists the device tree a kernel needs without boot.efi: `/chosen` (boot-args, boot-uuid, random-seed, memory-map), `/efi/platform` (FSB and TSC frequency), `/efi/configuration-table` (ACPI), `/options`. A direct template for starting the kernel from the VMM. Settle the licence before copying code.
- A kernel collection of about 70 kexts boots, so a small collection is workable.
- `rd=md0` works as a root on x86 with ext4.
- Its patches show that missing AppleImage4 and AMFI can be reduced to "no trust caches" (its `bsd/kern/kern_trustcache.c:582-589`).

**Doesn't apply**

- Its kexts and AMFI replacement: the wrong kernel version, and Apple's macOS 15 programs expect Apple's signing and entitlement checks.
- Its boot arguments and ext4 root.

## 5. Kexts for our guest

### 5.1 What XNU itself insists on

| Kext | Without it |
|---|---|
| corecrypto | Panic "kernel prng has not been installed" when other CPUs start (`osfmk/prng/prng_random.c:413`); panic "corecrypto not registered!" (`libkern/crypto/corecrypto_aesxts.c:52`) |
| pthread | Panic "pthread kernel extension not loaded" (`bsd/pthread/pthread_shims.c:318`) |
| AppleImage4 | Panic "image4 interface not available" (`bsd/kern/kern_trustcache.c:584`) |
| AppleMobileFileIntegrity | Panic "amfi interface not available" (:589) or "stale" (:591) |
| AppleACPIPlatform, AppleACPICPU | No CPUs are counted, so `ml_wait_max_cpus` waits for ever |
| AppleRTC | 30 s wait in `IOKitInitializeTime` |
| IONVRAMFamily, or another publisher of `IONVRAM` | Another 30 s wait |
| A driver for the root disk and its file system | No root, then a panic |

### 5.2 Proposed list

Dependencies between closed kexts are **guesses** until `kmutil` resolves them; it refuses a set with missing ones.

| Group | Keep |
|---|---|
| Kernel parts | corecrypto, pthread, the `com.apple.kpi.*` set, IONVRAMFamily, IOSystemManagementFamily, ApplePlatformFamily, AppleNMI |
| Platform | IOACPIFamily, AppleACPIPlatform, AppleACPICPU, AppleAPIC, AppleRTC, AppleHPET, IOPCIFamily, AppleSMBIOS (**guess**) |
| Security | AppleImage4, AppleMobileFileIntegrity, CoreTrust, Sandbox |
| Storage | IOStorageFamily, then either AppleVirtIO with its storage part, or IOAHCIFamily + AppleAHCIPort + IOAHCIBlockStorage |
| File systems | apfs, AppleFileSystemDriver, AppleFSCompressionTypeZlib and Dataless, BootCache optional |
| tmpfs | Its own kext. It is **not** in XNU: `bsd/miscfs` has bindfs, deadfs, devfs, fifofs, mockfs, nullfs, routefs, specfs and union |
| Network, vsock | IONetworkingFamily, IOSkywalkFamily (**guess**), AppleVirtIO (network and socket) |
| Serial | None for the console: XNU drives the 16550 itself. IOSerialFamily only for a `/dev/cu.*` device |
| OpenCore's | Lilu and VirtualSMC only if something checks for an SMC. Dropping them needs a test |

### 5.3 What can go, and what stands in the way

| Group | Does XNU refuse to boot? | Likely consequence |
|---|---|---|
| Quarantine, AppleSystemPolicy (ASP) | No; they are optional MAC policies | Quarantine flags on files are ignored (**guess**) |
| Sandbox | No | launchd and system daemons expect it; keep it unless process 1 is ours |
| CoreAnalyticsFamily | No; looked up lazily (`osfmk/kern/core_analytics.c`) | Analytics only |
| AppleCredentialManager, AppleKeyStore, AppleSSE, AppleLockdownMode | No reference in XNU that panics | APFS and AMFI may link against AppleKeyStore (**guess**). **Prints most of the 9,027 bytes in stage 7** |
| HFS | No | Saves the failed 50 ms mount attempt |
| USB, HID, audio, graphics, Wi-Fi, Bluetooth, Thunderbolt | No | Smaller collection. The Simulator will need graphics kexts, so make that a second collection |
| CoreTrust | Not on x86: the panic (`kern_codesigning.c:591`) is on the ARM code-signing path | AMFI probably links against it (**guess**) |

Load order in the log: AppleImage4 → AMFI → Sandbox → Quarantine → AppleCredentialManager → AppleKeyStore → AppleLockdownMode → AppleSSE → CoreAnalytics → PCI and ACPI CPUs → ASP → IOAPIC, RTC, HPET → Lilu, VirtualSMC → AHCI → APFS → AppleFSCompression → AppleFileSystemDriver.

## 6. Suggested tests

One change per boot, three boots each, compared with `serial-pid1-a.log`:

1. `MEM=3G`: confirms the 4 GiB explanation. Expect 2 GB-like times.
2. `delay_above_gb=3` at 4 GB: "delaying init/free of page nums > 0xc0000" must appear, and stage 4 should collapse.
3. `serial=0`, timed over vsock.
4. `startup_debug=1 debug=0x8` once, to split stage 6.
5. A small kernel collection: times boot.efi's read and stage 6 together.
6. A static x86_64 process 1 (`bsd/kern/mach_loader.c:873` allows it): skips dyld, the shared cache and ignition, so it bounds the 4 s after `load_init_program`.

One naming trap: hyperkit's `-w` (called `WIRE` in our scripts) ignores unknown MSRs (`vmm/hv/src/hyperkit.c`, `strictmsr = 0`). It does not wire memory.
