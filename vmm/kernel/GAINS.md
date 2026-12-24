# What each kernel change is worth, and how Apple's kernel could get it

The product starts Apple's own collection (it is downloaded from Apple on each Mac), so a gain counts only if it can be had without
building a kernel: by what the VMM hands over, or by changing instructions in the guest's memory after loading.

All times are from GitHub's macos-15-intel runners, where uvm-vmm runs inside a VM. The first access to a 4 KB page of guest memory
costs about 100 µs there. A Mac that isn't a VM itself should pay far less, so the memory rows may be worth little on it. Nobody has
measured that yet.

| Gain | Size | How sure | With Apple's kernel |
|---|---|---|---|
| No firmware, OpenCore or boot.efi | about 10 s to the first command with our kernel, about 8 s with Apple's | 5 boots against 4, taking turns, our kernel only on the direct side; Apple's shipped collection on the direct boot in another session, 10.28 s (5 of 5) | Done: `kcboot` starts Apple's collection |
| Our kernel instead of Apple's, all else equal | 1.0 s | 4 boots against 5, taking turns, spread as large as the gain; one of ours hung | Not explained yet |
| Messages in whole strings (0001) | 3.7 s from kernel to shell with `serial=3` | 3 rounds of 3 | `serial=0` prints nothing, so there is nothing to save |
| Boot memory freed in runs (0003) | none seen | 3 rounds of 3 | Not needed: the direct boot loads the kernel low, without the gap that this patch frees faster |
| `pmap_init`'s tables not cleared (0202) | about 1.2 s | 1 to 2 boots, stopped early; to be repeated with its second version | The VMM's memory is zero already (0 of 10,633 pages weren't). `kcboot` takes the flag out of the loaded copy with `UVM_VMM_FRESH_MEMORY=1`; Apple's 15.8.3 kernel has the place exactly once. Not booted yet |
| Page structs set up later (0201) | small alone, about 0.6 s on top of 0202 | the same 2 rounds | `delay_above_gb=3` delays the top 1 GB, but `kernel_bootstrap_thread` then does the work before process 1. Skipping that call is a change in memory, and it needs what 0201's review found (free-memory targets, compressor, `mlock`) |
| Less memory, or less address space | not measured on the direct boot | queued | The VMM's choice. `pmap_init`'s tables cover everything up to the last address: 5 GB for a 4 GB guest, because 1 GB of it sits above 4 GiB, but 3 GB for a 3 GB guest |
| Fewer drivers | 0.5 s with 79 of them (9.81 s against 10.28) | 5 boots each, taking turns, one slow outlier |  `kmutil create` with Apple's kernel from the debug kit works, but the kit can't be shipped. Without it: leave drivers out through the device tree or `kcboot`'s copy of the collection |
| Process 1's start | about 2 s from `load_init_program` to its `main` | one log | Not the kernel's work. Mapping the library cache and checking its signature takes 0.6 s, `dyld` 1.1 s after that. XNU also starts x86_64 programs without `dyld` (`mach_loader.c`, "x86_64 static binaries allowed"), so a static process 1 could prepare disks and network while the library cache is mapped for the agent. Not tried |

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
  without, 2.15 in the one boot with everything else. It's out of the settings and gets timed both ways (scripts 463 to 466 of the next run).
- The longer wait for the root disk has its cause in `delay_above_gb`. A request for contiguous memory calls `vm_free_delayed_pages_contig()`,
  which sets up 1 GB of the put-off page structs at once while less than 1 GB is free. The first AHCI driver runs into that: 1.4 s.
  `UVM_VMM_PAGE_CHUNK=1` makes it 16 MB in the loaded copy. Not booted yet.
- `keepsyms=1` keeps the collection's `__LINKEDIT`, 13.3 MB of the guest's memory. `UVM_VMM_LINKEDIT=0` leaves it out from the start
  instead (`kcprep.c`). Not booted yet.
- `UVM_VMM_TRIM=1` takes object numbers that nothing refers to out of the kext list (`kctrim.c`). Not booted yet.
- One boot as shipped crashed in Apple's kernel 4 s after its start (page fault at address 3 while the drivers matched). Cause unknown.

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
