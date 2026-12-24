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
