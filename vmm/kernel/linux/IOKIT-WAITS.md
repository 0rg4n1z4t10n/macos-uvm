# What a macOS start waits for between the kernel's first line and process 1

Source read: XNU 11417.140.69 (x86_64). Paths are relative to `osfmk/`, `bsd/`, `iokit/`, `libkern/`, `libsa/` in that tree. `PD:` means the PureDarwin copy under `pd/src/Kernel/Extensions`: older Apple releases (IOPCIFamily 428, IOStorageFamily about 218-260), so line numbers and details may differ from the shipped driver.

Every statement carries one of these marks where it matters:

- **[S]** the source shows it. **[M]** measured: our own kernel in software emulation, or the 14 serial logs of real Macs on branch `vmm-logs/51498685485-kernel` (firmware boots, 4 vCPUs, 4 GB, serial on). **[I]** I infer it. **[closed]** no source; measure from outside.
- **DEV** = works only on a DEVELOPMENT or DEBUG kernel. No mark on a boot argument means RELEASE reads it.

The logs are not of the 8.2 s direct boot. They show order and proportion; the seconds need repeating on that boot.

## 1. Short answer

1. There is no fixed sleep on the normal path. The source has many limits (30 s, 60 s, 10 s), but each is the end of an event wait, not a time that is always spent. The logs agree: after the memory setup there is no silent gap above 0.86 s [M].
2. The assumption "most of the rest is the disk drivers and the wait for the root disk" is **not supported**. In all 14 logs the first drive is ready 0.4 to 2.8 s *before* the "rooting via boot-uuid" line [M]. From that line to process 1 takes 0.6 to 1.7 s [M].
3. Until the closed CPU driver registers the other processors, everything runs on **one** vCPU, whatever the VM's CPU count [S]. The logs put that point 0.7 to 3.5 s after the `mig_table` line [M]. In 10 of 14 logs the credential manager and its Secure Enclave companion do all their work (1.0 to 1.4 s, much of it printing) before it.
4. All drivers that hang on `IOResources` start one after another on one thread [S]. The boot thread waits for that queue to end, twice.
5. The property lists of *all* bundles are parsed and catalogued by the boot thread. Parsing grows in proportion to size, cataloguing with the square of the number of personalities [S, M].

## 2. The order of events, and who waits

| Step | Where | Runs on | Waits for |
|---|---|---|---|
| Boot thread tied to CPU 0 | `kern/startup.c:708`, released `:895` | CPU 0 | - |
| Parse all kext lists, make kext objects, fill the catalogue | `:766` → `libsa/bootstrap.cpp:249`, `:220` | boot thread, interrupts off | nothing (pure work) |
| Matching begins | inside `:766`, runs from `:781` | config threads, priority 80, below the boot thread's 95 | a free CPU |
| Security kexts loaded | `:796` → `bootstrap.cpp:505` | boot thread | the global kext lock |
| Kext bootstrap code removed | `:841` | boot thread | (known, patch 0003) |
| CPU count known | `:865` → `osfmk/i386/machine_routines.c:857` | boot thread | the ACPI CPU driver [closed]; **no time limit** |
| BSD start | `:882` | boot thread | |
| RTC and NVRAM present | `bsd/kern/bsd_init.c:695` → `iokit/Kernel/IOStartIOKit.cpp:76-84` | boot thread | two `IOResources` keys, 30 s limit each |
| Filesystem kexts done | `bsd_init.c:885` → `iokit/bsddev/IOKitBSDInit.cpp:700-712` | boot thread | the whole `IOResources` queue, 30 s limit |
| "rooting via ..." printed | `IOKitBSDInit.cpp:744` on | boot thread | - |
| Root disk | `IOKitBSDInit.cpp:904` | boot thread | the matching service, 60 s rounds |
| Mount, then process 1 | `bsd_init.c:891`, `:1045` | boot thread | disk reads |

The config threads get CPU 0 only when the boot thread blocks. So work of the boot thread before `ml_wait_max_cpus` delays ACPI, and ACPI delays the CPUs [S].

## 3. Every wait, limit, sleep and retry

### 3a. On our path

| Where | Value | When it is hit | What avoids it |
|---|---|---|---|
| `machine_routines.c:857` | event, no limit | always, until all CPUs have registered | ACPI ready earlier; fewer things ahead of it on CPU 0 |
| `osfmk/i386/mp_native.c:75`; `mp.c` near 262 | 100 µs per CPU, then a poll until it is up | per extra CPU | small. If a CPU never answers: 1 s delay, then halt (`mp.c:476`) |
| `IOStartIOKit.cpp:80` `IORTC` | 30 s limit | only if AppleRTC [closed] has not published yet | VMM offers a normal RTC; keep AppleRTC |
| `IOStartIOKit.cpp:84` `IONVRAM` | 30 s limit | only if the NVRAM driver [closed] has not published. **A direct boot without EFI runtime services could spend all 30 s here**; 8.2 s in total says it does not today | keep AppleEFINVRAM working, or check this first when a boot takes 30 s longer |
| `IOKitBSDInit.cpp:700-712` | 30 s limit, prints `!BSD` | always waits for the `IOResources` queue to go through a round after `IOBSD` is published | fewer drivers on `IOResources` (section 4) |
| `IOKitBSDInit.cpp:59-64`, `:904` | 60 s rounds (120 DEV), prints "Still waiting for root device" | until the root medium is registered | faster disk path; RAM disk. `wdt=-1` only silences the message |
| `IOService.cpp:5116`, called from `:5126` | event, no limit | driver or nub with an `IOResourceMatch` of its own; the config thread is held meanwhile | drop the driver, or publish the resource earlier |
| `IOService.cpp:4207` | until user space | drivers with property `IOMatchDefer` | nothing to gain: they are already out of the way |
| `bsd/kern/lockdown_mode.c:65` | event on `IONVRAM`, no limit | own thread; blocks others only if they ask for the state early | NVRAM published |
| `bsd/kern/decmpfs.c:233` | 10 ms, doubling | first read of a compressed file before the compression kext is up | **matters if you move AppleFSCompression later** (cut 4) |
| `libkern/coreanalytics/coreanalytics_shim.cpp:53`, `:186` | event, no limit; 5 tries of 1 ms | thread that reports analytics early | keep CoreAnalytics' hub if something waits on it |
| `iokit/Kernel/IOPlatformExpert.cpp:475`, `:1554`; `IOMapper.cpp:206` | event, no limit | driver that asks for an interrupt controller or mapper not yet there | parent registered first; no VT-d in our VM |
| `PD: IOPCIFamily/IOPCIBridge.cpp:1297`, `IOPCIDevice.cpp:518` | `IOSleep(10)` | a function is moved out of a low-power state | VMM shows functions in D0, or without the power capability |
| same, `IOPCIBridge.cpp:1405-1420` | 2 ms polls, up to 1 s | device's vendor id reads as absent after power-up | VMM answers config reads at once |

### 3b. Present in the source, not on our path

| Where | Value | Why not |
|---|---|---|
| `IOKitBSDInit.cpp:716` | 5 s | only from the second attempt to mount root. If a boot is 5 s longer than usual, look here first |
| `bsd/kern/bsd_init.c:903`, `:965` | minutes | network root only |
| `iokit/bsddev/DINetBootHook.cpp:114`, `:258` | quiet wait without limit; 30 s | disk image roots only (`rp0`, `boot-ramdmg-*`), see section 6 |
| `IOKitBSDInit.cpp:882` | registry quiet | only with `io=0x1000000`; don't set it |
| `IOKitBSDInit.cpp:999` | registry quiet | only with `io=` logging flags for the service tree or memory |
| `IOKitBSDInit.cpp:1047` | 30 s | not built for x86 |
| `iokit/Kernel/IOService.cpp:80` | 120 s | user-space drivers only |
| `IOService.cpp:5682` | quiet limits stretched ×4 | quiet waits only. The registry cannot go quiet before kernelmanagerd runs, so nothing may wait for that before process 1 |
| `IOServicePMPrivate.h:37`, `:195`, `:489`; `IOServicePM.cpp:8696` | settle timers; 10 s, 100 ms, 15 s | settle timers are compiled out; the others are limits for a driver that never answers |
| `PD: IOMediaBSDClient.cpp:383`, `:959` | 1 s; 10 s rounds | only if a device node can't be made, or a medium is torn down while open |
| `PD: hfs/core/hfs_iokit.cpp:171` | 5 s | HFS root only |
| Port reset and spin-up in the AHCI driver | [closed] | our controller resets at once and implements only port 0, so empty ports cost nothing [S in our VMM] |

**Delayed or low-priority matching threads:** none exist. `randomDelay()` is commented out and I found no caller for `waitMatchIdle`.

### 3c. What each root argument makes IOFindBSDRoot do

| Setting | Waits for (matching) | Remark |
|---|---|---|
| `rd=md0` | nothing after the `IOBSD` wait | wins over `boot-uuid`; panics if md0 was not set up |
| `rd=disk0s2` | any `IOService` with that BSD name | **ignored** when `/chosen` holds `boot-uuid` or `root-matching` |
| `rd=uuid` or `rd=*uuid` | `IOResources` with `boot-uuid-media` | needs boot argument `boot-uuid=`; panics without it |
| `/chosen` `boot-uuid` (ours) | the same | published by AppleFileSystemDriver after it has seen the right medium |
| `/chosen` `root-matching` | exactly the dictionary (XML text) you hand over | read before `boot-uuid`; no helper driver |
| `rp0=` | a normal root first, then the image | slower by design |
| nothing | `IOMedia` of type `Apple_HFS` | never appears on an APFS disk, so waits for ever |

## 4. How matching runs in parallel, and where it does not

| Fact | Where |
|---|---|
| Up to 500 config threads; boot argument `iocthreads=` lowers it. The limit is not a bottleneck | `IOService.cpp:498` |
| One job per nub. Different nubs can run on different CPUs, once there are any | `IOService.cpp:5350` |
| **All drivers for one nub are probed, then started, one after another on one thread** | `:3847`, `:4227`, `:4970` |
| `IOResources` is one nub. Its jobs go to the head of the queue | `:6011` |
| Every published resource puts `IOResources` through another full round | `:5033` |
| Who waits for a resource is woken only after the whole round, not when the key appears | `:5414-5437`, `:6561` |
| One arbitration lock, one notification lock, one kext lock (held while a kext loads, builds its C++ objects and starts) for the whole system | `IOService.cpp:243`, `:358`; `OSKext.cpp` load path |
| Catalogue: shared lock to look up, exclusive to add. Each kext load tries to add its personalities again and compares them all | `IOCatalogue.cpp:231`, `:441`, `:464`; `OSKext.cpp:6813` |

What one nub costs: a copy of every personality of its class *and all parent classes*, inserted one at a time into a sorted list (`IOCatalogue.cpp:218`, `libkern/c++/OSOrderedSet.cpp:203-331`), so the square of their number. Then one dictionary copy and one comparison each. Consequences:

- Leaving out a kext whose class no nub has (USB, audio, Thunderbolt) saves parse and catalogue time, but nothing in matching.
- Leaving out a kext on `IOPCIDevice` or `IOResources` saves again for each PCI device or each round.
- Even our driverless kernel makes 4 to 5 `IOResources` rounds [M].

Measured, millions of instructions, `-icount`, codeless kexts made for the purpose [M]:

| Personalities (list size) | Parse and make objects | Fill the catalogue | Matching start to mount |
|---|---|---|---|
| none | 0.15 | 0.06 | 32 |
| 600, one class (223 KB) | 53 | 73 | not noted |
| 600, all on `IOResources` | not noted | not noted | **552** |
| 1200, 8 classes (483 KB) | 116 | 171 | not taken |
| 2400, 8 classes (892 KB) | 206 | **620** | not taken |
| 2000, 4 classes, one is `IOResources` (710 KB) | 163 | 474 | 412 |

So parsing costs about 0.24 M instructions per KB. Apple's recovery collection has 239 bundles and a 4.34 MB list; the "loaded" set 0.41 MB; the 58-kext set 0.33 MB [M, from the logs].

## 5. What each kext costs at start

| Work | Where | Paid by |
|---|---|---|
| XML text into objects | `libsa/bootstrap.cpp:249` | every bundle, by list size, drivers used or not |
| Kext object, identifier table, page protection per segment | `OSKext.cpp:2032`, `:2307` | every bundle, by size of its code |
| Personalities into the catalogue | `bootstrap.cpp:220` | every bundle, **square** of the number |
| Symbol linking | - | nobody: the collection is prelinked and the linker is not built in on x86 |
| Dependencies, executable set-up | `OSKext.cpp:6644`, `:6705` | loaded kexts only |
| Panic list and summaries rebuilt from scratch, two protection changes | `OSKext.cpp:6772`, `:6775` | each loaded kext, by number already loaded (square) |
| C++ constructors, start routine | `OSKext.cpp:8452`, `:8454` | loaded kexts only, under the kext lock |
| Security hooks registered | the kext's own start [closed] | kexts marked `AppleSecurityExtension`, on the boot thread, before anything else |
| Core crypto and similar (`com.apple.kec.*`) | `bootstrap.cpp:657` | always loaded if present |

**Trap when trimming:** if a personality that matches names a bundle that is not in the collection, matching for that nub stops until user space can load it (`IOService.cpp:4000`). When you remove a kext, also remove every codeless bundle whose personalities point to it.

## 6. The root disk path

In sequence, each step starting only when the one above has registered:

AHCI port [closed] → AHCI disk driver [closed] → `IOBlockStorageDriver` (opens, asks for medium) → `IOMedia` for the whole disk → partition scheme → `IOMedia` per partition → APFS container [closed] → synthesized disk and volumes [closed] → AppleFileSystemDriver publishes `boot-uuid-media` → one more `IOResources` round → `IOFindBSDRoot` returns → `vfs_mountroot` tries each filesystem in turn.

| Part | Commands or time | Source |
|---|---|---|
| GUID probe | 3 reads, one after another | `PD: IOGUIDPartitionScheme.cpp:312`, `:343`, `:429` |
| FDisk probe | 1 or more | `PD: IOFDiskPartitionScheme.cpp:298` |
| Apple map probe | 1 or more | `PD: IOApplePartitionScheme.cpp:272` |
| The filter | only "whole disk" media; **all three probe even when the first succeeds**, because starts come after all probes | `IOService.cpp:3847`, scores 4000/3000/2000 |
| Again for the APFS synthesized disk | possible, it is a whole disk too | [I] |
| "rooting via" → "Waiting on" → `boot-uuid-media` | 0.04-0.08 s, then 0.20-0.69 s | [M] |
| Published → "Got boot device" | 0.04-0.19 s | [M] |
| HFS tried first on an APFS volume, fails | 0.05-0.10 s | [M], `bsd/vfs/vfs_subr.c:1202` |
| APFS mount → process 1 | 0.30-0.66 s | [M] |
| APFS searches its checkpoints **twice** (container, then root mount) | 0.01-0.04 s each on some boots, 0.15-0.30 s on others; I think the host's file cache decides | [M], cause [I] |

### RAM disk root

| Way | What it skips | What it needs | State |
|---|---|---|---|
| md0: `RAMDisk` in `/chosen/memory-map` (address, size), `rd=md0` | all of IOStorageFamily, the driver chain and the root wait | the image below the first 1000 MB of physical memory, because the address is read through the boot page tables (`osfmk/i386/pmap.h:230`) | [M] with our own kernel, 64, 400, 900 and 940 MB reach process 1 in emulation; 1100 MB dies early |
| - with HFS+ | | a bare volume without partition map, and hfs.kext. The public code accepts the ioctls md lacks (`PD: hfs/core/hfs_vfsops.c:1201-1213`) | [S] should mount; not tried with Apple's kext |
| - with APFS | | APFS would have to mount without its IOKit container | [closed], **unknown; must be tried** |
| `/chosen` `boot-ramdmg-size` + `boot-ramdmg-extents` (`DINetBootHook.cpp:359`) | the AHCI commands, not the IOKit layers | the disk image kext in the collection; memory anywhere; `boot-uuid` works as usual. Adds two quiet waits (`:114`, `:258`) | [S] path exists, driver [closed] |

The recovery volume holds about 1.1 GB, so md0 needs it trimmed below about 900 MB. The VMM should map the image file copy-on-write as guest memory rather than read it in; then only touched pages cost anything. Root on md0 is read through `bcopy`, so data sits in memory twice.

## 7. Ten cuts, most promising first

The order is by structure and by the logs, not by promised milliseconds. "Lines" are serial lines. None needs a rebuilt Apple kernel.

**1. Get the credential manager off the single vCPU.**
Mechanism: it matches early, prints 81 lines (6.8 KB) and runs on CPU 0 before or against ACPI. *Try:* a collection without AppleCredentialManager, AppleSSE and what depends on them; as a cheap first test keep them and turn serial output off (`serial=0`), or keep the console but not IOLog (`serial=0x13`). *Measure:* time of the "ProcessorId=0" line, or break on `_ml_wait_max_cpus` return. With serial off, use breakpoints only. *Risk:* user space, AMFI or the key store may want the service; recovery may refuse some sign-in work. Don't drop AMFI itself.

**2. Bring the other CPUs up sooner.**
Mechanism: section 1, point 3. *Try in the VMM:* the smallest ACPI set that works (one DSDT, no extra SSDTs, short `_INI` and `_STA`), fewer devices in it, no table that makes the driver complain. *Measure:* first ACPI line → "ProcessorId=0"; `-c 1` against `-c 4` (little difference means the serial part dominates). *Risk:* low; a missing object can stop power-off or interrupts.

**3. Shrink the kext list itself, not only the code.**
Mechanism: section 4's table. *Try:* our own collection without unused bundles, and without unused personalities in the bundles we keep; look first at bundles with hundreds of personalities. `python3 -I kcpers.py <collection>` (next to this file; tried only on a collection I made up) lists sizes, personalities per class and what hangs on `IOResources`. *Measure:* breakpoints on `__ZN12KLDBootstrap21readStartupExtensionsEv` entry and return, then `_StartIOKitMatching`. In the logs, `mig_table` → next line. *Risk:* the trap in section 5; signed collections change.

**4. Shorten the `IOResources` queue before "rooting via".**
Mechanism: `IOFindBSDRoot` first waits for the whole queue. "dlil_init: All" → "rooting via" is 0.20 to 0.51 s [M]. *Try:* drop or delay drivers that match `IOResources` with `IOBSD`: file compression, system policy, tmpfs helper. To delay, change `IOResourceMatch` in the personality to a key published later. *Measure:* those two lines, or breakpoints `_IOFindBSDRoot` → "rooting via". *Risk:* compressed files are common on the system volume: without that kext in time, reads wait (`decmpfs.c:233`) or fail. Delay it, don't drop it.

**5. Warm image, or image in memory.**
Mechanism: the disk work after "rooting via" is mostly reads. *Try:* read the image into the host's cache before start, or map it; compare ten cold with ten warm starts. Then try `boot-ramdmg-*`, then md0 with a trimmed HFS+ volume, then md0 with APFS (one yes-or-no test). *Measure:* "rooting via" → `load_init_program`; the two checkpoint searches in the APFS lines. *Risk:* none for the warm cache; md0 takes memory and may upset tools that expect an APFS root.

**6. Name the root directly with `root-matching`.**
Mechanism: no AppleFileSystemDriver and no extra `IOResources` round between volume and root. *Try:* `/chosen` `root-matching`, a zero-terminated XML dictionary for the volume: provider `IOMedia`, `IOPropertyMatch` with its `UUID`. *Measure:* "Waiting on" → "Got boot device"; should save at least the 0.04-0.19 s above. *Risk:* closed code may still read `boot-uuid`, so leave that property in. A wrong dictionary waits for ever.

**7. One disk, one controller, few PCI functions at start.**
Mechanism: the logged VMs had three AHCI controllers: 42 serial lines, and three sets of ports, disks, probes and nodes. *Try:* only the root disk at start; put the rest behind the same controller or add them later. *Measure:* first AHCI line → first drive ready (0.29-0.77 s [M]); number of PCI nubs. *Risk:* low. By point 2 of section 1 this shortens the boot only once the boot thread really waits for the disk.

**8. Leave out hfs.kext when root is APFS.**
Mechanism: no failed HFS mount, one driver less on `IOResources`. *Try:* collection without it. *Measure:* "Got boot device" → first APFS mount line, 0.05-0.10 s [M]. *Risk:* HFS disk images and installers won't mount until it is loaded again.

**9. Fewer probe reads and a disk that says it is an SSD.**
Mechanism: remove the FDisk and Apple-map personalities from IOStorageFamily's list (at least 2 reads per whole disk less). Our controller also leaves IDENTIFY word 217 empty, and the guest log shows "isssd is (0)"; the value 1 means no rotation. *Measure:* command count and times in our own AHCI code between port start and "Got boot device". *Risk:* other disks with old maps are not read. The SSD flag changes read-ahead and throttling; I expect a gain but the source does not prove one.

**10. Quiet power management and PCI start.**
Mechanism: 10 ms sleeps when a function is not in D0 (3a). *Try in the VMM:* no power-management capability on emulated functions. *Measure:* PCI "configuration begin" → "end" (0.03-0.15 s [M]), breakpoint count on `_IOSleep`. *Risk:* low; sleep of the guest is not wanted anyway.

Not worth trying: `iocthreads=` (not the limit), `wdt=` (messages only), shorter limits (never reached), more vCPUs before cut 2.

## 8. Splitting the 6.3 s on a Mac

**Breakpoints by symbol** (they work with serial off). In order: `_InitIOKit`, `__ZN12KLDBootstrap21readStartupExtensionsEv`, `__ZN6OSKext33sendAllKextPersonalitiesToCatalogEb`, `_StartIOKitMatching`, `__ZN12KLDBootstrap22loadSecurityExtensionsEv`, `_OSKextRemoveKextBootstrap`, `_ml_wait_max_cpus`, `_IOKitInitializeTime`, `_IOFindBSDRoot`, `_vfs_mountroot`, `_load_init_program`. Note entry **and** return: `_ml_wait_max_cpus`, `_IOKitInitializeTime` and `_IOFindBSDRoot` are the main places where the boot thread waits for drivers; the kext lock inside `loadSecurityExtensions` is a fourth. If they are small together, the time is work on the boot thread, and faster drivers will not help; a smaller collection may.

**One more pair answers "which driver":** count and time `__ZN9IOService14startCandidateEPS_` per thread; the argument's class name names the driver.

| Boot argument | Shows | Note |
|---|---|---|
| `io=0x4` | "start took N ms" for every driver start above 500 ms (`IOService.cpp:4978`) | quietest useful flag; also prints starts |
| `io=0x34` | starts, matches, config threads | much text: at 10-13 ms per serial line it distorts the times |
| `kextlog=0x24`, `0x26` | kexts loaded; also start routine called and returned | says what is really loaded |
| `startup_debug=1 debug=0x8` | start-up phases | |
| `trace=N` + `iotrace=0x80000` | busy and quiet events of each service in the kernel trace | read out from user space later |
| "Waiting_..." thread names, `yield_delay_us`, `platform_stall`, IOTRACE rings | | **DEV** |

**Three quick experiments that decide most:** (a) `serial=0` against serial on, timed by breakpoints; (b) 1 against 4 vCPUs; (c) cold against warm image. Each needs ten starts: the logs vary by more than a second for the same set.

## 9. What stays open

- How many personalities Apple's real collection has (not on this machine), so how much the square term costs. `kcpers.py` answers it.
- How the time inside closed drivers divides: ACPI, AHCI, RTC, NVRAM, APFS, credential manager.
- In all 14 logs the first line of the system policy kext ("ASP: initializing"), which I take to be the boot thread loading security kexts, comes 0.03 to 0.1 s after the CPUs register. So the boot thread may already be held up there, before `_ml_wait_max_cpus`. The kext lock is my guess [I]. Break on entry and return of `loadSecurityExtensions` to see.
- Whether APFS mounts from md0.
- Whether a direct boot shows the same order as the logged firmware boots. If ACPI wins the race for CPU 0, as in 4 of 14 logs, cuts 1 and 2 save less.
