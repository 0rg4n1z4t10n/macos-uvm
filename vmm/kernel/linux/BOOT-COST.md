# What the kernel itself costs, from its first instruction to process 1

Our own XNU with patches 0001 and 0003, 4 GB, no driver of Apple's, in QEMU with KVM on a GitHub Linux runner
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

## The proposals

Both are off unless their boot arguments are there.

- **0201**, `delay_above_mb=256 delayed_low=1`. The page structs above 256 MB are set up later. Process 1 can use memory
  before that's finished: with `uvm_touch=1` our first program fills 1 GB at once, reads it back and finds every page
  right, and afterwards as many pages are free as without the change.
- **0202**, `fresh_memory=1`. Only valid when nothing has written to free memory before the kernel starts, so with the
  direct boot, never after a firmware. `fresh_memory=2` checks this and prints how many pages weren't zero (0 of
  12,753 here).

`boot/bench.py profile` overstates code that leaves the guest, like the serial output, because the guest is
stopped there more often. That's why the table goes by `compare`.
