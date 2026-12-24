# What each kernel change is worth, and how Apple's kernel could get it

The product starts Apple's own collection (it is downloaded from Apple on each Mac), so a gain counts only if it can be had without
building a kernel: by what the VMM hands over, or by changing instructions in the guest's memory after loading.

All times are from GitHub's macos-15-intel runners, where uvm-vmm runs inside a VM. The first access to a 4 KB page of guest memory
costs about 100 µs there. A Mac that isn't a VM itself should pay far less, so the memory rows may be worth little on it. Nobody has
measured that yet.

Our own build is the instrument: a source change shows what a saving is worth, then we look for a way to give it to Apple's kernel.
There are four ways: a boot argument, what the VMM hands over (memory layout, device tree, a shorter kext list, disks), a few changed
instructions in the loaded copy, or none.

| Saving | With our kernel | With Apple's shipped kernel | How, and why not more |
|---|---|---|---|
| No firmware, OpenCore or boot.efi | 8.2 s to the first command (5 of 5) against 18.1 to 18.8 | **Yes**: 10.3 s (5 of 5), another session | Hand-over. `kcboot` starts Apple's collection |
| Page structs set up later | 0201: from 256 MB on, in the background; about 0.6 s on top of the next row (2 rounds) | **Yes**: memory setup 4.4 s down to 2.8 (5 boots each) | Boot arguments `delay_above_gb=1 max_valid_dma_addr=512`. The kernel accepts no limit below 1 GB; `UVM_VMM_LOWMEM=512`, which moves the memory above 4 GB, gets around that: about 0.3 s less memory setup, not seen in the total (4 boots each) |
| The work that was put off comes back in 1 GB steps | not needed with 0201 | **Yes**: the root disk is there 0.3 to 0.4 s sooner (3 boots against 3) | Two constants in the loaded copy, `UVM_VMM_PAGE_CHUNK=1` |
| `pmap_init`'s tables not cleared | 0202: about 1.2 s (1 to 2 boots) | **Yes**: 1.3 s of memory setup (5 boots each) | One byte in the loaded copy, `UVM_VMM_FRESH_MEMORY=1`. Right only because a new VM's memory is zero |
| The collection's `__LINKEDIT` given back page by page | 0003 frees it in runs: no gain seen (3 rounds) | **Yes**: 1.3 to 1.5 s between the CPUs and BSD (5 boots each) | `keepsyms=1`, which costs 13.3 MB, or leaving it out from the start (`UVM_VMM_LINKEDIT=0`) |
| A shorter kext list | the same list, so the same | **Yes**: 1.4 s (6 boots each), 0.8 of it in reading the list | Hand-over, `UVM_VMM_TRIM=1`: 0.64 MB instead of 4.33 |
| Fewer drivers in the collection | with the kit's `kmutil` | **Partly**: 0.5 s with 79 drivers (5 boots each), but that collection needs Apple's debug kit, which we can't ship | The list can drop a driver's matching entries (`UVM_VMM_DROP_DRIVERS`); its code still gets loaded into memory |
| Messages in whole strings | 0001: 3.7 s with `serial=3` (3 rounds) | **Not needed** | `serial=0` prints nothing |
| Our build itself, all else equal | **nothing**: 5.04 s against 4.82 (4 boots each, taking turns, today's default settings) | nothing to bring over | The 1.0 s seen before (8.84 against 9.81, before these settings) is gone, see below |
| First uses of memory by the processors that wait to be started | the same | **Yes**: 0.7 s, 3.11 against 3.81 to the agent's answer, 3.49 against 4.18 to the first command (3 rounds, 3 of 3, `500.log`) | The VMM alone, `UVM_VMM_AHEAD=FILE` with a list from an earlier start (`UVM_VMM_TOUCHED`); nothing in the guest changes |
| Small disk reads without a second thread | the same | **Yes**: 0.2 s, 3.45 against 3.68 and 3.89 against 4.12 (3 rounds, `501.log`) | The VMM alone, `UVM_VMM_READ_NOW=128` |
| Smaller tables (an eighth of the page buckets, 512 MB of page structs) | the same | **Yes**: about 1 s with other small cuts together, 6.26 against 7.27 (4 rounds, `495.log`); one by one not timed yet | `UVM_VMM_SET=vm_page_bucket_count=131072`, `UVM_VMM_LOWMEM=512` |
| More read ahead at a page fault, no wait before a message between processors | the same | Unclear: 4.49 against 4.75 (4 rounds, `499.log`); the first name lookup 0.75 against 1.03 s (2 starts each) | `UVM_VMM_SET=preheat_min_bytes=32768:262144`, `UVM_VMM_FAST_IPI=1` |
| The page structs above 1 GB, 5 s later or by a thread that gives way | the same | 5 s later: faster, but **`mlock` fails** until they are set up. The thread isn't timed yet | `UVM_VMM_PAGES_LATER`, `UVM_VMM_PAGES_PRIORITY=20` |
| Kexts that a VM never uses, out of the loaded collection | the same | **Yes**: 0.8 s, 5.35 against 6.16 (3 rounds that vary a lot, `505-lost3.log`). 132 of 211 left out; what stops working without each group is in [KEXTS.md](KEXTS.md) | `UVM_VMM_KEXTS=FILE`, their entries and fixups taken out of the loaded copy |
| Fixups and symbol tables done by the VMM | the same | **Yes**: about 0.5 s on top of the row above, 4.81 against 5.35 (the same 3 rounds) | `UVM_VMM_LINKEDIT=0`, then without `keepsyms=1` |
| All of these but `UVM_VMM_AHEAD` (`most+link` in `trace.sh`) | the same | **Yes**: 1.5 to 1.9 s, rounds on two Macs in [BUDGET.md](BUDGET.md) | The settings of the rows above |
| Process 1's start | the same | the same, about 1.4 to 2.2 s from exec to `main` | Not the kernel's work: the library cache is mapped and checked, then `dyld` runs |

## The time before process 1, Apple's kernel

A profile (one sample per ms and processor, no messages), Apple's kernel with the 79 drivers that recovery loads, 4 GB, 4 processors, one
boot on one of GitHub's slower Macs (`order-apple.txt`, `prof-apple.txt` on `vmm-logs/51563408947-kernel`). Seconds from the VMM's start.

| From | To | Seconds | What | What takes it away |
|---|---|---|---|---|
| 0.00 | 0.74 | 0.7 | The VMM starts and loads the collection; the kernel fixes up its headers | |
| 0.74 | 2.74 | 2.0 | `vm_page_bootstrap`, 1.8 of it page structs in `pmap_startup` | `delay_above_gb=1 max_valid_dma_addr=512` |
| 2.74 | 3.96 | 1.2 | `pmap_init` zeroes its tables | `UVM_VMM_FRESH_MEMORY=1` |
| 3.96 | 4.60 | 0.6 | Locks, zones, CPUs, the drivers' property lists (0.09; 0.75 to 1.7 with all of the shipped collection's) | a shorter driver list |
| 4.60 | 6.26 | 1.65 | `OSKext::removeKextBootstrap` gives the collection's `__LINKEDIT` back page by page, each with a message to every processor. The drivers' matching threads spin on a lock meanwhile, and BSD starts only afterwards | `keepsyms=1` |
| 6.26 | 7.28 | 1.0 | `bsd_init`: buffers, network, the root disk (about 0.2) | `nbuf=1024` for a part |
| 7.28 | 9.1 | 1.85 | Process 1 from exec to `main`: exec and unpacking 0.3, the library cache's signature 0.45, `stat64` calls that read APFS nodes one at a time 0.85 (215 reads, 4 ms each) | not the kernel's work |

## What the changes take away, stage by stage

Apple's shipped collection, averages in seconds over five rounds that took turns (run 51563408947, four Macs, all slower than the one
that gave 9.0 s). The total varies by seconds from boot to boot, the stages much less. `steps.py` makes this table.

| | Boots | Memory setup | Drivers' lists | CPUs up to BSD's buffers | Root disk | Process 1, exec to `main` | First command, five rounds |
|---|---|---|---|---|---|---|---|
| as shipped | 4 | 4.44 | 1.37 | 2.21 | 0.54 | 2.12 | 12.14 (1 of 5 crashed) |
| `delay_above_gb=1 max_valid_dma_addr=512 nbuf=1024` | 5 | 2.75 | 1.10 | 3.54 | 0.59 | 3.50 | 13.18 |
| `UVM_VMM_FRESH_MEMORY=1` | 5 | 3.17 | 1.25 | 2.74 | 0.70 | 2.16 | 11.74 |
| `keepsyms=1` | 5 | 4.69 | 1.23 | 1.17 | 0.62 | 2.22 | 11.73 |
| all of these | 5 | 1.81 | 1.28 | 0.68 | 1.74 | 3.34 | 10.42 |

- With everything together the first command comes 1.7 s sooner, in four of five rounds. 1 GB and 2.5 GB of memory filled and read back were right.
- `nbuf=1024` seems to make process 1 a second slower: about 3.1 s from exec to `main` in the boots with it, about 2.0 in those
  without, 2.15 in the one boot with everything else. It's out of the settings.
- The longer wait for the root disk has its cause in `delay_above_gb`. A request for contiguous memory calls `vm_free_delayed_pages_contig()`,
  which sets up 1 GB of the put-off page structs at once while less than 1 GB is free. The first AHCI driver runs into that: 1.4 s.
  `UVM_VMM_PAGE_CHUNK=1` makes it 16 MB in the loaded copy.
- `keepsyms=1` keeps the collection's `__LINKEDIT`, 13.3 MB of the guest's memory. `UVM_VMM_LINKEDIT=0` leaves it out from the start
  instead (`kcprep.c`).

Since then the disks are on virtio-blk and the first two settings, the byte and `keepsyms=1` are the default. Six rounds that took turns
on three Macs (`466.log` on `vmm-logs/51581846145-kernel`), Apple's shipped collection:

| | Boots | Memory setup | Drivers' lists | CPUs up to BSD's buffers | Root disk | Process 1, exec to `main` | First command (range) |
|---|---|---|---|---|---|---|---|
| default | 6 of 6 | 1.67 | 1.19 | 0.98 | 0.93 | 2.05 | 8.32 (7.1 to 10.7) |
| `UVM_VMM_PAGE_CHUNK=1` | 5 of 6 | 1.98 | 1.50 | 1.21 | 0.52 | 1.76 | 8.23 (7.1 to 9.4) |
| `UVM_VMM_TRIM=1`: a kext list of 0.64 MB instead of 4.33 (`kctrim.c`) | 6 of 6 | 1.85 | 0.42 | 1.04 | 1.01 | 1.61 | 6.96 (6.3 to 7.7) |
| both, and `UVM_VMM_LINKEDIT=0` | 6 of 6 | 1.75 | 0.50 | 1.20 | 0.55 | 1.64 | 7.02 (4.5 to 8.7) |

The shorter list becomes the default. The other two save their time in their stage, but the total doesn't show it.

Single changes on top of the last row, on one more Mac (`467.log`, `468.log`), stages and first command in seconds:

| | Boots | Memory setup | Drivers' lists | CPUs up to BSD's buffers | Root disk | Process 1 | First command |
|---|---|---|---|---|---|---|---|
| nothing more | 4 | 1.50 | 0.52 | 0.86 | 0.50 | 1.58 | 6.06 |
| `UVM_VMM_LOWMEM=512`, so that 512 MB of page structs are set up early and not 1 GB | 4 | 1.16 | 0.56 | 1.15 | 0.53 | 1.82 | 6.59 |
| `UVM_VMM_EARLY_CLASSES=AppleAPFSContainerScheme` | 3 | 1.67 | 0.51 | 1.01 | 0.80 | 1.53 | 6.77 |
| Smaller vnode and file event tables, no Xsan | 3 | 1.45 | 0.52 | 1.08 | 0.57 | 1.76 | 6.81 |
| 128 bytes of clock memory (`UVM_VMM_SMALL_RTC=1`) | 3 | 1.73 | 0.56 | 1.22 | 1.21 | 1.87 | 7.98 |

None of them helps the total. Only `UVM_VMM_LOWMEM=512` saves time in its stage, about 0.3 s.

## Our kernel against Apple's

Both with the 79 drivers that recovery loads and the default settings (`quick` in `direct.sh`), four rounds that took turns on one quick
Mac (`492.log`, `493.log` on `vmm-logs/51597840138-kernel`). Apple's is the kernel of the debug kit, the same build as the shipped one.

| | Boots | Memory setup | Drivers' lists | CPUs up to BSD's buffers | Root disk | Process 1 | First command (each boot) |
|---|---|---|---|---|---|---|---|
| Apple's | 4 of 4 | 1.09 | 0.26 | 0.67 | 0.73 | 1.20 | 4.82 (4.82, 4.91, 4.72, 4.83) |
| Ours: public source, patches 0001 and 0002, no link-time optimization | 4 of 4 | 1.15 | 0.26 | 0.55 | 0.81 | 1.26 | 5.04 (5.66, 4.95, 4.44, 5.11) |

Ours isn't quicker: no stage differs by more than 0.12 s, and the four totals of ours spread over 1.2 s. The build options and the parts
that the public source lacks make no difference that these boots show.

## The crash while the processors start

Four of some 600 starts crashed on processor 0: `serial-macos-smp4.log` (51330732621), `serial-t-plain.log`
(51503431346), `panic-chunk-3.txt` (51581846145) and probably `hang-plain-3.txt` (51563408947, no registers). Of about 480 starts whose
log has a result row, 68 didn't get ready; most of those were experiments, 8 have no known cause. In the three with registers, `rcx`,
`rsi`, `r10` to `r13` and `r15` are those of the 100 µs wait in which `start_cpu` waits for processor 1, and the kernel had just returned
to an address from the wrong place on the stack: `rsp` was wrong. At that moment the VMM called `hv_vcpu_create` for processor 1 while
processor 0 ran. Now all processors exist before the first one runs (`create_aps` in `hyperkit.c`). That this was the cause isn't proven.

## The direct boot's time, one boot with messages

Our kernel, 4 GB, 4 processors, `serial=3` (`serial-log-1.log` on `vmm-logs/51542450532-kernel`). Seconds from the VMM's start.

| From | To | Seconds | What |
|---|---|---|---|
| 0.00 | 1.13 | 1.1 | The VMM starts and loads the collection. Includes the test's own start: `sudo` and the listener for the ready line |
| 1.13 | 3.10 | 2.0 | Page structs: `pmap_startup` |
| 3.10 | 4.39 | 1.3 | `pmap_init`'s tables |
| 4.39 | 5.03 | 0.6 | Logs, security policies, ACPI tables |
| 5.03 | 5.42 | 0.4 | PCI, AHCI, the disks |
| 5.42 | 5.93 | 0.5 | BSD's start: buffers, network, crypto |
| 5.93 | 6.35 | 0.4 | APFS finds and mounts the root volume |
| 6.35 | 7.28 | 0.9 | Process 1 is loaded: `libignition`, the library cache and its signature |
| 7.28 | 8.35 | 1.1 | `dyld` up to `main` |
| 8.35 | 8.92 | 0.6 | Process 1 and the agent, up to the ready line |

Nothing waits for the root disk for long. Memory setup is the largest part (3.3 s), process 1's start the second (2.0 s).
