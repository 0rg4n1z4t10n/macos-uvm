# What the kernel itself costs, from its first instruction to process 1

Our own XNU, 4 GB, no driver of Apple's, in QEMU with KVM on a GitHub Linux runner
(Xeon 6975P-C, run 51540287281, 20 rounds each, 2026-12-24). The milliseconds are that machine's and say nothing about a
Mac. The bytes and the exits hold for any hypervisor.

| | 1 processor | 4 processors |
|---|---|---|
| Unchanged XNU | 169.5 ms | 168.4 ms |
| 0001, whole strings to the serial port | 123.7 | 124.1 |
| 0003, unmap in runs | 169.5 | 168.2 |
| Both | 123.4 to 123.6 | 123.4 to 123.9 |
| Both, with 0201 and 0202 of `proposals/` | 109.5 | 88.4 |
| The same with `nbuf=1024` | 104.7 | 88.5 |

0001 was faster in 20 of 20 rounds, on an AMD runner in 17 and 18 of 20. 0003 does nothing here: without Apple's kexts little is given back in small pages. Its
place is a Mac.

A second runner (AMD EPYC 7763, run 51542685285) was noisier and said the same: 0201 and 0202 together were faster in 16 of
20 rounds with one processor (median 41 ms) and in 19 of 20 with four (median 55 ms).

There are no fixed waits: in the profile all processors are never idle at once.

## The largest items

| Item | Cost here, of 124 ms | Memory it touches | What cuts it |
|---|---|---|---|
| Serial output, about 2,900 exits | about 45 to 50 ms, an estimate from what 0001 saved per exit | | Fewer messages. 0001 already halved the exits |
| One struct per page of memory (`pmap_startup`) | 27 ms | 52 MB | 0201: set up the first 256 MB, leave the rest to a thread with low priority, or to the first caller that runs short. XNU does this itself above 8 GB |
| Zeroing the page tables' bookkeeping (`pmap_init`) | 8 ms | 48 MB | 0202: don't zero memory that the VMM already hands over as zeros |
| Buffer headers (`bsd_bufferinit`) | 3 to 5 ms | 7 MB | `nbuf=1024` instead of 16,384. Could slow down file systems that read a lot of metadata; not measured |
| Everything else: IPC, IOKit's core, BSD, network stack, exec | about 35 ms | 25 MB | Nothing in it stood out above 3 ms in the profile |

With all of it the kernel touches 49 MB instead of 152 up to process 1, 18 MB of that being the loaded image. On our Macs
the first use of a page costs far more than here, so these two proposals may matter more there. That's a guess until a Mac
has run them.

## In our own VMM

The same in uvm-vmm (its commit 708a0bb with the device tree property for 0202), AMD EPYC 9V45, 4 GB, run 51549997075, median of 20
rounds in rotating order. Each column was faster than the unchanged kernel in 20 of 20 rounds. Proposals 0201 and 0202 are their second
versions here, and "byte" is 0202's effect without rebuilding (`skip-zeroing.py`).

| Processors | Unchanged | 0001, 0003 | with 0202 | with byte | with 0201 | with 0201, 0202 |
|---|---|---|---|---|---|---|
| 1 | 443.9 ms | 390.0 | 313.6 | 309.4 | 264.7 | 189.4 |
| 4 | 454.9 ms | 395.3 | 323.0 | 319.1 | 275.1 | 197.0 |

The two proposals save more here than in QEMU because the first use of memory costs more: `pmap_init()` took 98 ms instead of 20,
and the kernel left the guest 38,000 times instead of 3,700. That fits guest memory being mapped 4 KB at a time. QEMU asks
Linux for 2 MB pages (`madvise(MADV_HUGEPAGE)`), uvm-vmm at that commit doesn't. The runners differ too, so
this was a likely reason and not a proven one. The next section's VMM asks for them, and the difference is gone.

## Where the rest goes

uvm-vmm at 36df591, which gives the guest 2 MB pages; Xeon 6973P-C, 4 GB, run 51556279587, 20 rounds. "Settings" is the unchanged
kernel with `delay_above_gb=1 max_valid_dma_addr=512 nbuf=1024`, "byte" the unchanged kernel after `skip-zeroing.py`. These two need
no rebuilt kernel.

| Processors | Unchanged | Settings | Byte | Settings, byte | 0001, 0003 | 0001, 0003, 0201, 0202, `nbuf=1024` |
|---|---|---|---|---|---|---|
| 1 | 173.7 ms | 195.5 | 165.1 | 191.3 | 127.6 | 98.4 |
| 4 | 173.7 ms | 144.3 | 166.4 | 138.2 | 130.4 | 91.1 |

With 4 processors the settings were faster in 20 of 20 rounds. With one they were slower in all 20: the boot thread then sets up the
delayed pages itself, before process 1. They have side effects: `mlock` fails until the delayed pages are in, and transfers for drivers
that ask for 32-bit memory are copied when their buffer lies above 512 MB.

`boot/bench.py leave` times every exit from the guest. For the last column, one processor, 95 ms in that run:

| What | Exits | Time | What cuts it |
|---|---|---|---|
| Serial output (`serial_puts`) | 2,998 | 40 ms | Fewer messages. One exit per character remains even with 0001, because KVM hands `rep outsb` over byte by byte |
| First use of memory | 34 | 5.5 ms | Little left with 2 MB pages |
| Local interrupt controller, by memory access | 429 | 5.3 ms | x2APIC, if the VMM offers it |
| CPUID, MSRs, control registers, interrupts | about 390 | 1.3 ms | - |
| The kernel's own code | - | about 43 ms | Spread widely |

So on this machine a silent kernel without drivers would need about 55 ms, by subtraction and not measured. With 4 processors the interrupt controller
takes 15 ms, counted over all of them.

## Memory the kernel touches until process 1

Our unmodified build in emulation, 4 processors, 4 GB: which guest pages were written to for the first time, read from QEMU's page map
at each step. "Settings" is `delay_above_gb=1 max_valid_dma_addr=512 nbuf=1024` with the byte in `pmap_init`.

| KB | Unchanged | Settings | What could shrink it further |
|---|---|---|---|
| Kernel, boot tables and the RAM disk with process 1 | 21,008 | 21,008 | Apple's collection is larger, about 65 MB with 14 MB of `__LINKEDIT` |
| Page hash (`vm_page_bootstrap`) | 5,124 | 5,124 | Nothing: a power of two above the number of pages, no argument |
| Page structs (`pmap_startup`), 56 bytes each | 56,220 | 14,056 | Less memory below 4 GB, see below |
| `pmap_init` | 51,124 | 1,420 | - |
| From there to `kernel_bootstrap_thread` | 4,636 | 4,700 | About 40 allocations; the largest are 1.9 and 1 MB |
| Rest of `kernel_bootstrap_thread` | 2,000 | 2,000 | - |
| Buffer headers (`bsd_startupearly`), 296 bytes each | 7,716 | 604 | `nbuf` |
| Network clusters (`mbinit`) | 2,084 | 2,100 | 1/64 of the pool, twice. `mbuf_pool` shrinks the whole pool with them ([DISK-WAIT.md](DISK-WAIT.md)) |
| Rest of `bsd_init` | about 4,500 | about 4,600 | - |
| Loading process 1 | 2,368 | 2,800 | - |

`bsd_init` itself touches 14 MB, half of it buffer headers. So most of its second on a Mac can't be first use of memory. Once the
headers are small, it waits for the disk's drivers.

### Less memory below 4 GB

The kernel sets up all pages below the limit of `delay_above_gb` at once, and that limit can't be below 1 GB. But what counts is the
address, not the amount: with 256 MB below 4 GB and the rest above, `delay_above_gb=1` alone delays everything above, and
`max_valid_dma_addr` isn't needed. That argument has a cost of its own, copies for drivers that ask for memory below 4 GB.
`UVM_VMM_LOWMEM=256` lays the memory out like that. The window for devices stays at 3 GB.

uvm-vmm at c0192f671a with the changes that are now in the kernel branch, KVM, 4 processors, 4 GB, run 51581551621, median of 20 rounds, with a made-up kext list of
2.5 MB. All but the first with the kext list's unused IDs gone, and from the third on the byte in `pmap_init`; no rebuilt kernel.

| | Page structs | Whole start |
|---|---|---|
| Unchanged | 35.6 ms | 452.9 ms |
| Kext list without unused IDs | 35.8 | 305.8 |
| And the byte | 35.9 | 297.0 |
| And `delay_above_gb=1 max_valid_dma_addr=512 nbuf=1024` | 13.1 | 274.1 |
| Instead `delay_above_gb=1 nbuf=2048`, 3 GB low | 28.5 | 287.7 |
| The same, 512 MB low | 9.5 | 269.8 |
| The same, 256 MB low | 7.8 | 266.1 |
| And no drivers for `IOUSB*` | 7.8 | 180.3 |

With one processor every delay makes the start slower than the byte alone, by 8 to 33 ms. The memory tests passed 14 of 14 in uvm-vmm
(3 GB, 512 and 256 MB low; 2, 4 and 8 GB in all), and all pages were zero in the 6 that count them. Locking 16 MB in process 1 right after the start
still fails with 512 or 256 MB low, as it does with `max_valid_dma_addr`. I suggest 512: Apple's collection takes 50 to 65 MB of it, and
drivers that need memory below 4 GB share the rest.

The byte is only right when nobody has used the memory. In QEMU it panicked with these arguments ("page is referenced"): SeaBIOS leaves 54
pages behind just below the end of low memory, where the tables then land. uvm-vmm's direct boot has no firmware.

### `nbuf`

The kernel makes `nbuf` buffer headers and, for reads and writes of file data, `nbuf` more if it's below 4,096, else half of it
plus 2,048 (`bsd/dev/unix_startup.c:113-134`). The default at 4 GB is 16,384 and 10,240.

- The first kind holds directories and other metadata of HFS+ and similar file systems. Whether APFS uses them can't be seen in the
  public source. `sysctl kern.maxnbuf=16384` after the start takes the limit away again; the kernel then adds headers as they're needed
  (`vfs_bio.c:3722`).
- The second kind limits how many transfers run at once. 128 are kept for paging, and all disk images together get 40%
  (`vfs_bio.c:4442-4490`). It can't be raised later.

`nbuf=2048` gives 2,048 of each, 1.2 instead of 7.7 MB, and leaves 1,920 transfers at once. `nbuf=1024` saves 0.6 MB more.

But on a Mac process 1 took about a second longer to load with `nbuf=1024` (`vmm/kernel/GAINS.md`), more than the headers cost. So
leave `nbuf` alone unless 2048 or 4096 is shown not to do the same.

## The proposals

The numbers above are from their first versions. Every one leaves the kernel as it was until it's switched on, except 0203,
which is a fix.

- **0201**, boot arguments `delay_above_mb=256 delayed_low=1`. The page structs above 256 MB are set up later, by a thread
  with low priority or by whoever needs memory first. The first version made the kernel compress memory while free memory
  was still waiting (321,013 pages at 2 GB with 4 processors), kept too low a target for free memory and refused `mlock`
  early on. A review found all three. The second version compresses none, has the same target as without it and locks. Contiguous and low memory: `tests/contiguous.patch`
  gets the same answers with it and without.
- **0202**, needs no boot argument but the VMM's word that memory is fresh: [NOTES-0202.md](proposals/NOTES-0202.md), also
  for kernels that aren't rebuilt.
- **0203** fixes a crash in Apple's public source. The kernel publishes the address of its commpage while the mapping is
  still read-only. A timer interrupt or a context switch on any processor writes a time stamp there, and in that moment it can't take
  the page fault: panic. The window is as long as the first write's page fault, so it's rare on a fast machine.
  `tests/commpage-race.patch` with `uvm_commpage_wait=200000` holds the window open and shows the crash every time;
  with 0203 the same wait is harmless.

`uvm_touch=1` and `uvm_press=1` make our first program use a quarter and 80% of the memory right after its start and check what it
reads back.

`boot/bench.py profile` overstates code that leaves the guest, like the serial output, because the guest is
stopped there more often. That's why the table goes by `compare`.
