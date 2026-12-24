# Where one start's time goes

The fastest set of 24 December 2026 (HFS+ root, static process 1, shorter driver lists, `delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1`,
zeroing skipped, `PAGE_CHUNK=1`, `PAGES_LATER=5000`, all processors created first, virtio-blk, vmnet; 4 processors, 4 GB), with Apple's shipped kernel
15.8.3, on one quick GitHub Mac: `497.log` and `trace-*` on `vmm-logs/51597840138-kernel`.

Four starts without tracing: 4.44, 4.54 and 4.58 s from the command that starts the VM to the end of the first command, and 7.12 for the first one after the disk
was made, which is left out below. The times are the average of the other three. What a stretch consists of comes from the traced starts, in
proportion. Tracing costs: the VMM's samples 0.4 s, the kernel's own trace 0.8 (0.7 to 1.3 of it for its buffers, before `BSD`), both 2.0.
One traced start (both-1) never got past the start of the kernel; nothing says why yet.

`vmm/tools/budget.py` follows the path that decides the finish: from the end backwards through whoever woke whom and through each disk
request. "First uses" are 4 KB pages that the guest uses for the first time: each leaves the VM and takes 0.11 to 0.13 ms here.

## The budget

| From | To | s | What | First uses | On a physical Mac |
|---|---|---|---|---|---|
| 0 | 0.17 | 0.17 | `direct-boot.sh`, `sudo`, start of our VMM | - | the same |
| 0.17 | 0.32 | 0.15 | The VMM: 0.01 for the devices, 0.09 for copying the collection and shortening the kext list, 0.05 for the rest of the hand-over | - | less |
| 0.32 | 0.67 | 0.35 | `vstart`: the kernel applies the collection's fixups, 0.15; the headers of each kext, 0.15; page tables, 0.05 | 2,930 | next to nothing |
| 0.67 | 0.70 | 0.02 | `cpuid`, some 230 times | - | next to nothing |
| 0.70 | 0.83 | 0.14 | Hash table of the memory pages | 1,280 | next to nothing |
| 0.83 | 1.22 | 0.38 | `pmap_startup`: one struct per page of the first GB | 3,700 | next to nothing |
| 1.22 | 1.27 | 0.05 | `pmap_init` | 420 | next to nothing |
| 1.27 | 1.32 | 0.05 | Rest up to there | 120 | |
| 1.32 | 1.46 | 0.14 | `kalloc_init`: sorts the allocation types by name | 950 | a little |
| 1.46 | 1.50 | 0.04 | Log queues | 330 | next to nothing |
| 1.50 | 1.58 | 0.08 | Other zones and stacks | 700 | next to nothing |
| 1.58 | 1.61 | 0.03 | The kernel debugger's memory (`kdp_init`) | 270 | next to nothing |
| 1.61 | 1.66 | 0.04 | I/O Kit's classes | 350 | a little |
| 1.66 | 1.76 | 0.10 | Drivers' lists: the XML of the collection, 0.07; the kexts, 0.03 | 560 | about a third |
| 1.76 | 1.95 | 0.19 | Crypto self tests 0.04, compression 0.01, the first drivers start 0.10, waits between them 0.04 | 1,160 | about a third |
| 1.95 | 2.18 | 0.23 | Processors 2 to 4, platform drivers. `removeKextBootstrap` 0.09: a message to every processor for each page range, 80 of 87 ms in `pmap_flush_tlbs` | 200 | small |
| 2.18 | 2.51 | 0.33 | `bsd_bufferinit`: zeroes the headers of all disk buffers, 0.29 | 2,350 | next to nothing |
| 2.51 | 2.78 | 0.28 | Rest of BSD: network buffers 0.09, tables of vnodes and names 0.04, others under 0.02 each | 2,000 | small |
| 2.78 | 2.82 | 0.03 | Mounting the root | 200 | small |
| 2.82 | 2.93 | 0.11 | Process 1: loading it, and 0.06 for the page tables of the shared region (`pmap_nest`) | 500 | small |
| 2.93 | 3.76 | 0.83 | From process 1 to the agent's `main`: **190 disk requests, one after the other, 0.42**; **the library cache's signature, copied twice, 0.28**; hashes of the pages it uses 0.07; the rest 0.06 | 3,000 | requests about a tenth, signature 0.03 |
| 3.76 | 4.03 | 0.27 | The agent: starts five processes at once, network card, data disk. 0.06 waiting for a processor, 0.05 for the disk, 0.03 messages between processors | 260 | half |
| | **4.03** | | **The host has the agent's answer** | | |
| 4.03 | 4.25 | 0.22 | The test itself: `sudo` and a new Python on the host | - | not part of the product |
| 4.25 | 4.47 | 0.21 | The command: Python's connection 0.03, `/bin/sh -c true` 0.18, of it **60 disk requests, 0.11**, first uses 0.03, hashes 0.01 | 300 | a third |
| 4.47 | 4.52 | 0.05 | The test itself: a third Python for the time | - | not part of the product |

Unexplained: 0.04 s, the gaps between the samples and the kernel's clock.

Added up:

| s | What |
|---|---|
| **2.2** | First uses of a page, some 18,000 one after the other, 12,800 of them before the other processors start. All but about 0.3 s of it before the root disk is mounted |
| **0.6** | 270 disk requests that a program waits for, one at a time. Of the 2.2 ms each takes, the disk's answer is there after 0.6; the rest are interrupts and switches between processors and threads |
| **0.4** | Shell script, `sudo` and Python around the VM: 0.17 before, 0.27 after |
| 0.28 | The library cache's signature, itself mostly first uses: 1,400 pages read, 1,400 copied |
| 0.15 | Our VMM before the kernel starts |
| 0.15 | Setting the timer at each switch between threads, 5 exits a time |
| 0.12 | Checking hashes and self tests |
| 0.12 | Messages between processors |
| 0.5 | Everything else |

**On a physical Mac the first line and most of the second should nearly vanish**, since leaving the VM costs a few microseconds there. Nobody has measured it.

## Our own kernel, and a smaller collection

`498.log`, the same Mac and disk, collections with only the 79 drivers that recovery loads, 36 MB instead of 66. Two starts each without tracing, one traced.

| Seconds from the command to | The root disk mounted | Agent's answer | First command |
|---|---|---|---|
| Shipped collection, Apple's kernel (above) | 2.82 | 4.03 | 4.52 |
| 79 drivers, Apple's kernel | 2.50 | 3.69 | 4.11 |
| 79 drivers, our kernel | 2.63 | 4.19 | 4.68 |

- **The smaller collection saves 0.3 to 0.4 s with the same kernel**: `vstart` takes half the time, because it goes over every page of every kext that has a
  pointer in it, used or not. Our loader can leave the unused kexts out of the loaded copy.
- Our kernel's extra 0.4 s all come after the root is mounted. The traced starts don't show them: from there to the agent both kernels took
  1.35 and 1.30 s, with the same number of disk requests, exits and first uses. Two starts each, so this may be chance.
- Nothing in Apple's trace was left unclear enough to need trace points of our own.

## After the first command

`PAGES_LATER=5000` puts off setting up 3 GB of page structs, and with them the pageout daemon, which the same thread becomes afterwards. The traced start shows it: 1.7 s of one processor, from 9.7 to 11.4 s after the command,
10,350 first uses, 786,000 pages each put on the free list under the lock that every allocation needs. The other processors stay free, but the thread has the kernel's
priority (95, and it never gives way), so a program on that processor waits. `UVM_VMM_PAGES_PRIORITY=20` gives the work a thread of its own that does give way; not timed yet.

## What to cut, largest first

| | What | Gain here | On a physical Mac | Effort | Apple's kernel |
|---|---|---|---|---|---|
| 1 | The processors that wait use the pages first (`UVM_VMM_AHEAD`) | up to 1.5 s, if exits of several processors run side by side | next to nothing | written, being tried | yes, nothing changes in it |
| 2 | Process 1 asks for everything the start will read, in a few large requests before the programs need it (`F_RDADVISE` with a list from an earlier start) | 0.4 to 0.5 | 0.03 to 0.05 | a day's work at most: static process 1 and a list on the disk | yes |
| 3 | More read around each page fault (`preheat_min_bytes`): the simple form of 2 | 0.1 to 0.3 | a little | written, being tried | yes, one variable |
| 4 | A smaller signature for the library cache, or a smaller cache | 0.15 to 0.25 | 0.02 | first process's branch has parts of it | yes |
| 5 | Our own start instead of a script and `sudo` | 0.1 to 0.15 | the same | belongs in the `uvm` tool | - |
| 6 | Leave the kexts that a VM never uses out of the loaded copy, or apply the collection's fixups in the VMM | 0.3 to 0.4 without 1 | a little | some days for the first, the second was written once (`fcf2767`) | yes, in the loaded copy |
| 7 | Fewer disk buffers (`nbuf`, 21,000 headers now) | 0.25 without 1 | next to nothing | one boot argument, slowed process 1 on the old disk type; to be timed again on this one | yes |
| 8 | 512 MB instead of 1 GB of page structs at the start (`UVM_VMM_LOWMEM`), a smaller hash table | 0.3 without 1 | next to nothing | written, 6.26 s against 7.27 with others (`495.log`) | yes |
| 9 | Fewer exits per disk request: timer, interrupts between processors | 0.1 to 0.2 | next to nothing | written | yes |

## Quick wins, even if small

| What | Gain here |
|---|---|
| Measure the first command through the connection that is already open: the test's own 0.27 s aren't boot time | 0.27 of the figure, nothing of the boot |
| The VMM answers small disk reads in the processor's own exit instead of another thread | some 0.05 |
| No memory for the kernel debugger (`kdp_init`) | 0.03 |
| No crypto self tests (`fips_mode`), if a boot argument allows it | 0.03 |
| Sorted allocation types, done once in the loaded copy | 0.05 to 0.1 |
| `cpuid`: 230 exits | 0.02, not ours to change |
