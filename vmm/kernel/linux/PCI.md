# What PCI and ACPI cost before the disk driver can start

macOS 15 x86_64, direct boot in `vmm/hv`. Study only, nothing changed or started. Source prefixes: C = `IOPCIConfigurator.cpp`, B = `IOPCIBridge.cpp`, D = `IOPCIDevice.cpp`, M = `IOPCIMessagedInterruptController.cpp` (all IOPCIFamily-681.140.3), X = XNU 11417.140.69, V = `vmm/hv/src/lib` on `claude/project-thread-zzi2w0`.
Marks: **[S]** read in source, **[M]** measured in a log, **[I]** my inference, **[closed]** can't be known from source.
Logs: `order-*`, `prof-*`, `process-1.txt` on `vmm-logs/51563408947-kernel`: three profiled boots (image, apple, quick), one each, serial off, 4 vCPUs. They have **7 PCI functions** (3 AHCI, net, vsock, host bridge, LPC) and AHCI. No log of a virtio-blk direct boot splits this stretch, so direct-boot figures are calculated.

## 1. Conclusion

1. **PCI configuration is not a big item.** IOPCIFamily makes about **445** config accesses for host bridge, virtio-blk, vsock and LPC (567 with net). That is about 40 to 55 ms. About 330 of them are reads that our VMM can turn into plain memory reads.
2. **An exit costs far more than 5 to 30 µs on these Macs: about 70 to 120 µs** [M, section 2]. Our own code takes about 2 to 5 µs of a typical one. So only *fewer exits* help, not faster handlers, with two exceptions in our VMM: IOAPIC writes and the first SMC key (points 4 and 5).
3. **The clock chip costs more than PCI.** AppleRTC's start makes about 3,000 port accesses and takes 0.30 to 0.40 s of a processor [M]. In the quickest boot BSD's start stood still for it: `bsd_bufferinit` ends at 3.681, `AppleRTC::start` at 3.802, `vfsinit` starts at 3.812, and between the two BSD calls is only `IOKitInitializeTime`, which waits for `IORTC` (X `bsd/kern/bsd_init.c:689-699`, `iokit/Kernel/IOStartIOKit.cpp:80`). In "apple" the RTC was long done and the same gap is 2 ms. So this wait shows up once `removeKextBootstrap` is out of the way (`keepsyms=1`).
4. **Our IOAPIC stops every vCPU for each table write**: 69 to 79 writes, 10 to 21 ms, directly before PCI starts [M]. Easy to fix.
5. There is no sleep on our PCI path [S]. Boot arguments can't remove an access [S].

## 2. What an exit costs

Guest time at the instruction, divided by the exits. VMM time is taken out for the ports.

| Boot | Port access (RTC + SMC) | Config access (guest time / 817 calculated) |
|---|---|---|
| image | (191+163-38) ms / 3,273 = 97 µs | (79+17) ms = 118 µs |
| apple | (129+125-26) / 3,225 = 71 µs | reads only, 56 ms / 642 = 87 µs |
| quick | (157+122-30) / about 3,280 = 76 µs | (68+18) ms = 105 µs |

This fits the first-touch figure of about 100 µs in GAINS.md. A Mac that is not itself a VM should be much cheaper [I]; nobody has measured one. Milliseconds below use 87 to 118 µs for config and 70 to 100 µs for ports.

## 3. The sequence [S]

`IOPCIHostBridge::probe` makes the shared data and the configurator (B:503). `IOPCIBridge::start` (B:1116) then calls, one after the other: `addHostBridge` → `configure` → scan and size, allocate, make nubs (C:574, 3220-3228); `probeBus` → capabilities of *all* nubs, then publish them in slot order (B:3389-3701).

| Step | Accesses for blk or vsock | Where |
|---|---|---|
| Scan: id, header, class, look for PCI Express, multifunction bit | 7 | C:2230-2352, 1909 |
| Size 6 BARs and the ROM: 4 each, plus command register | **31**, implemented or not | C:2687-2816 |
| Allocate: latency timer written 4 times, BAR written back | 16 | C:4130, 4166-4205, 4529 |
| Properties | 3 | C:874-922 |
| Capabilities: ten searches, each from the start of the list | **37 to 40** | B:3408-3672, C:2538 |
| Copy of 16 registers for matching and sleep | 16 | B:3003 |
| Interrupt set-up, once a driver asks | 10 | B:5758-5779, M:414, 642-683 |
| **Sum** | **120 to 123** | host bridge 95, LPC 79 |

- **Slots:** 32 on bus 0 (C:590-591). An empty one costs 1 read (C:2230, 2273-2277). Functions 1 to 7 are read only if the header has the multifunction bit (C:1909-1912); ours doesn't. No other bus is scanned.
- **Totals:** direct boot 361 reads + 84 writes = 445; with net 567; the profiled set 817. Script: `count-pci.py` next to this file. Check: it predicts 19 to 22 reads of the status register per profiled function (LPC 14, too few to be listed), the log has 20 to 27, so the closed drivers and AML add a few.
- **Extended space** is read only for a function with PCI Express, for us the host bridge: 6 reads at 0x100, answered 0.
- **Memory or port 0xCF8?** Closed (`AppleACPIPCI`), but measured: accesses arrive at `0xE00xxxxx`. All ports other than RTC and SMC together have 91 exits in "image". Leaving out MCFG would presumably mean 0xCF8, two exits per access [I]. Keep it.
- **BARs already right:** the address is kept, but sizing and writing back happen anyway (3901 sets the change bit for every new range, 4153 only skips address 0). Nothing is skipped. Exception: a host bridge function (class 0x060000) isn't sized (C:2514).
- **Sizing stops all processors:** each function is sized inside `mp_rendezvous_no_intrs`, only CPU 0 works, the others spin with interrupts off (C:2615-2666, X `osfmk/i386/mp.c:873`). Measured 62, 20, 32 ms for six functions. It holds up the RTC thread too.
- **One at a time:** configuration and `probeBus` hold one work loop (B:869, 3716). Matching does not: `registerService` hands each nub to another thread. So a slow driver doesn't block the next nub, but the disk's nub waits until all functions are configured and all lower slots published. Matching compares saved copies (B:4074): no exits.
- **Sleeps, all not taken by us:** CRS answer 0xffff0001 (C:2282), link training (C:1714, needs a PCI Express bridge), D3 to D0 10 ms (D:609, 627, needs a power-management capability, we have none), Thunderbolt (B:3081), reset and FLR (D:954, only after an earlier driver). `kIOPCIHostBridgeMatchTimeout` doesn't exist in this source. Power-on is a no-op, state starts as On (D:237, 306, B:1515).

**Boot arguments:** `pci=` sets bits, `npci=` clears them (B:723-726, list in `IOPCIConfigurator.h:137-178`); our log shows `0xc3080`. `pci=1,2` logs, `8` adds error-reporting searches, `0x10000` FPB, `0x10000000` forces pauses: all add work. Others: `pci64` (C:155), `pci-workloop-timeout-ms`, `pci-aspm-default`, `pci-l1ss-override` (B:182-224), `pci-dev-aspm-default` (B:3257), `intcpumax`, `forceintcpu` (`IOPCIBridgeLegacy.cpp:78-82`), `pci-dev-mapper` (`AppleVTD.cpp:691`). None saves an access for us.

## 4. ACPI and the older devices

Our tables: RSDP, RSDT, XSDT, MADT, FADT, FACS, HPET, MCFG, a fixed 2,604-byte DSDT and an SSDT with processors and SMC (V `acpitbl.c:68-78`, 1100-1176). The DSDT has 17 devices and 36 methods; 32 methods belong to 8 link devices that only the old PIC mode needs (V `pci_irq.c:283-335`).
A shorter set for one bus and N processors: XSDT, MADT, FADT, FACS, MCFG, one DSDT with `PC00` (`_BBN`, `_CRS`, constant `_PRT`), RTC, SMC, N processors. That drops 8 link devices, COM1, COM2, SIO, PIC, TIMR, HPET: 14 nubs that each get matched, 35 of 36 methods.

| Time before PCI, serial off [M] | image | apple | quick |
|---|---|---|---|
| ACPI platform start → PCI bridge start | 333 ms | 190 ms | at least 129 ms |
| of it: starting 3 processors | 165 | 63 | 82 |
| of it: IOAPIC start | 30 | 19 | 32 |
| PCI bridge start → AHCI driver start | 560 | 393 | 173 |

With serial on, first "ACPI:" line to "PCI configuration begin" is 1.31 and 1.30 s (`serial-marks-*.log`), but about 110 lines of the security drivers print in between. Much of "PCI start → driver" was waiting on the lock that `removeKextBootstrap` hammers: 188 ms of 412 in "image" sit in one thread creation.

| Device | XNU itself | Closed drivers, seen in the logs | Can it go? |
|---|---|---|---|
| RTC | no port access; waits up to 30 s for `IORTC` | 1,235 reads + 1,238 index writes (0x70/71), 256 + 264 (0x72/73) | No. Halve its memory instead |
| 8254, PIC | nothing in `osfmk`, `pexpert`, `iokit` | not among the top 40 exits; at most 91 for all other ports | The DSDT entries, probably [I] |
| HPET | `osfmk/i386/hpet.c` has no caller in XNU | "HPET: probeHPET() failed" in both logs | Table and device, probably [I] |
| IOAPIC | none (MADT is read from memory, `osfmk/i386/acpi.c:626`, `i386_init.c:959`) | 69 to 79 data writes, 72 to 82 selects | No, but see rank 1 |
| SMC | none | about 280 accesses; one takes 19 to 28 ms in *our* handler | No (Dont Steal Mac OS X waits for it) |
| PS/2, fwctl, SMBIOS | no port access for them | not seen | They cost nothing while unused |
| LPC function | - | only seen as a PCI function | Test: the RTC must move out from under `ISA` |
| Host bridge function | its id is read; the only check that uses it is already met by "is a VM" (C:624-631) | unknown | Test |

## 5. Interrupts

- With `-W` our virtio devices and AHCI offer MSI, not MSI-X (V `virtio.c:130-152`, `pci_ahci.c:2490`).
- **IOPCIFamily does not prefer MSI.** It resolves the legacy pin first, so that is interrupt 0; MSI comes second, and the driver picks (`msiDefault` is false, B:5691-5716). AHCI took the **legacy** one although MSI was there: its handler runs under `IOSharedInterruptController` [M]. What AppleVirtIO takes is closed; our VMM sees it as a write of the MSI enable bit.
- MSI-X is used only for class 0x020000 or without an MSI capability (B:3425), and one vector only unless the driver asks (M:469-473).
- Set-up: MSI 5 accesses, then 3 to enable. Legacy 2, plus IOAPIC writes. Per interrupt: one EOI exit either way; legacy virtio also needs a read of the ISR register to drop the line, about 0.1 ms. MSI also avoids the shared controller, whose set-up took 110 ms in "apple" (mostly lock waiting [I]).
- Interrupt pin 0 in config space makes MSI the only interrupt (B:5758-5760).

## 6. Ranked list

| # | Change in our VMM | Saves (estimate) | Risk | Test |
|---|---|---|---|---|
| 1 | **IOAPIC:** `vioapic_write` (V `vmm/io/vioapic.c:355-361`) stops all vCPUs even for masked entries. Do it only for entries that are unmasked after the write, and on unmasking | 10 to 21 ms, on the serial path | Low; a level interrupt unmasked without it would hang, hence "on unmasking" | Mac: `prof` row "0xfec00010 write" from 130-300 µs to about 3 |
| 2 | **RTC with 128 bytes on the direct boot:** `_CRS` length 2 instead of 8. The second bank was added for OpenCore's VirtualSMC (V `vmm/io/vrtc.c:1053`), which the direct boot doesn't load. That comment also says macOS adapts | At least 520 exits, 36 to 52 ms; more if the checksum (111 to 166 ms) then covers half the bytes [I]. Up to 0.13 s of waiting is at stake | Low to medium: the old panic, sleep data | Mac: 0x70-0x73 counts, `AppleRTC::start`, gap `bsd_bufferinit` → `vfsinit` |
| 3 | **Config space as read-only memory:** one page per function at `0xE0000000`, mapped read-only; writes still exit and update the page. `pci_fbuf.c:80,135` already maps pages outside RAM, though writable | 445 → about 115 exits, 29 to 39 ms; sizing stops the other CPUs for about half as long | Medium: is a write to a read-only page delivered to us cleanly; the first read of a page still faults | KVM (read-only slot) with any guest that scans PCI, then Mac |
| 4 | **Drop the LPC and host bridge functions** (RTC, SMC under `\_SB`) | 172 accesses, 15 to 20 ms, 2 nubs; with 3 only about 25 exits more | Medium: AppleACPIPCI may want slot 0. LPC alone first (78) | Mac, with and without |
| 5 | **Read the host's SMC keys when the VMM starts**, on its own thread, not in the first key read (`applesmc.c:77-122`) | 19 to 28 ms of one config thread | Low | `prof`: "0x300 out SMC" |
| 6 | **Short DSDT** (section 4), no HPET table | Unknown; 14 nubs fewer to match, perhaps 5 to 40 ms of CPU | Medium: closed interpreter; `_PRT` must stay right | Mac: ACPI start → PCI start; IOKit registry |
| 7 | **Interrupt pin 0** for functions with MSI | up to 1 exit per interrupt, shared-controller set-up | Medium: a driver without MSI support gets nothing | Mac: does the disk attach; exits per request |
| 8 | Disk in the lowest slot, so that its nub is published first | A few ms per function moved behind it | Low | Mac |

1 + 3 + 4 together: about 40 to 60 ms of the stretch before the disk driver. 2 matters for BSD's start, not for the disk. If 2 is not enough, `AppleRTC::updateChecksum` could be skipped in the loaded copy of the kernel: 111 to 166 ms [M], but it is a change in closed code.

**IOPCIFamily in our Linux-built kernel is realistic.** I type-checked all nine x86 files, unchanged, with that build's clang and headers (`-fsyntax-only`, as part of the kernel like `uvm_platform.cpp`): seven are clean, `IOPCIBridge.cpp` has one error (`nullptr` returned as `bool`), `AppleVTD.cpp` two (`sysctlbyname`, class size; without a DMAR table it can be stubbed). Needed besides: IOACPIFamily's header (PureDarwin has it), a host bridge class with six config functions (PureDarwin's `PDEcamPCI`, MIT, is a model), answers for MSI address and `_PRT` lookups. Not linked or run. It would check sections 3 and 6.3/6.4 exactly under KVM; it says nothing about AppleACPIPlatform, AppleRTC or AppleVirtIO.

## 7. Open

- The wait for the RTC is one boot. Repeat with `keepsyms=1`, serial off, on the virtio-blk direct boot, before and after rank 2.
- Why AppleRTC reads 1,235 times for 128 bytes [closed]. A log of the index sequence in our `vrtc.c` would show it.
- How many personalities are tried per PCI nub (no log), and what one ACPI nub costs.
- vsock reports class 0x020000 (V `pci_virtio_sock.c:1722`), so its nub is called "ethernet" (C:861) and network drivers may be tried on it.
