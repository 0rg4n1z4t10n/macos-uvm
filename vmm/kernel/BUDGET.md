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

| From | To | s | What | First uses | Physical Mac, s, **estimate** |
|---|---|---|---|---|---|
| 0 | 0.17 | 0.17 | `direct-boot.sh`, `sudo`, start of our VMM | - | 0.17, not counted |
| 0.17 | 0.32 | 0.15 | The VMM: 0.01 for the devices, 0.09 for copying the collection and shortening the kext list, 0.05 for the rest of the hand-over | - | 0.08 |
| 0.32 | 0.67 | 0.35 | `vstart`: the kernel applies the collection's fixups, 0.15; the headers of each kext, 0.15; page tables, 0.05 | 2,930 | 0.05 |
| 0.67 | 0.70 | 0.02 | `cpuid`, some 230 times | - | 0.00 |
| 0.70 | 0.83 | 0.14 | Hash table of the memory pages | 1,280 | 0.01 |
| 0.83 | 1.22 | 0.38 | `pmap_startup`: one struct per page of the first GB | 3,700 | 0.03 |
| 1.22 | 1.27 | 0.05 | `pmap_init` | 420 | 0.01 |
| 1.27 | 1.32 | 0.05 | Rest up to there | 120 | 0.02 |
| 1.32 | 1.46 | 0.14 | `kalloc_init`: sorts the allocation types by name | 950 | 0.03 |
| 1.46 | 1.50 | 0.04 | Log queues | 330 | 0.00 |
| 1.50 | 1.58 | 0.08 | Other zones and stacks | 700 | 0.01 |
| 1.58 | 1.61 | 0.03 | The kernel debugger's memory (`kdp_init`) | 270 | 0.00 |
| 1.61 | 1.66 | 0.04 | I/O Kit's classes | 350 | 0.01 |
| 1.66 | 1.76 | 0.10 | Drivers' lists: the XML of the collection, 0.07; the kexts, 0.03 | 560 | 0.04 |
| 1.76 | 1.95 | 0.19 | Crypto self tests 0.04, compression 0.01, the first drivers start 0.10, waits between them 0.04 | 1,160 | 0.07 |
| 1.95 | 2.18 | 0.23 | Processors 2 to 4, platform drivers. `removeKextBootstrap` 0.09: a message to every processor for each page range, 80 of 87 ms in `pmap_flush_tlbs` | 200 | 0.07 |
| 2.18 | 2.51 | 0.33 | `bsd_bufferinit`: zeroes the headers of all disk buffers, 0.29 | 2,350 | 0.05 |
| 2.51 | 2.78 | 0.28 | Rest of BSD: network buffers 0.09, tables of vnodes and names 0.04, others under 0.02 each | 2,000 | 0.05 |
| 2.78 | 2.82 | 0.03 | Mounting the root | 200 | 0.01 |
| 2.82 | 2.93 | 0.11 | Process 1: loading it, and 0.06 for the page tables of the shared region (`pmap_nest`) | 500 | 0.05 |
| 2.93 | 3.76 | 0.83 | From process 1 to the agent's `main`: **190 disk requests, one after the other, 0.42**; **the library cache's signature, copied twice, 0.28**; hashes of the pages it uses 0.07; the rest 0.06 | 3,000 | 0.17 |
| 3.76 | 4.03 | 0.27 | The agent: starts five processes at once, network card, data disk. 0.06 waiting for a processor, 0.05 for the disk, 0.03 messages between processors | 260 | 0.12 |
| | **4.03** | | **The host has the agent's answer** | | **0.88** |
| 4.03 | 4.25 | 0.22 | The test itself: `sudo` and a new Python on the host | - | not part of the product |
| 4.25 | 4.47 | 0.21 | The command: Python's connection 0.03, `/bin/sh -c true` 0.18, of it **60 disk requests, 0.11**, first uses 0.03, hashes 0.01 | 300 | 0.07 |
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

## The target: 2.5 s in GitHub's Macs, 1 s on a physical Mac

Set on 24 December. It counts from the start of our VMM to the answer to the first command, without the test's own Python and `sudo`: 0.17 to 4.03 s above, plus
0.21 for the command, so **4.07 s** for the start in the table. The next figures are for that kind of Mac, a quick one; others take up to half as long again.

### In GitHub's Macs

| Step | Saves | Leaves | |
|---|---|---|---|
| The full set | | 4.05 | measured, `497.log` |
| Waiting processors use the pages first (`UVM_VMM_AHEAD`) | 0.7 | 3.35 | measured, 3 of 3 rounds, `500.log` |
| Small disk reads answered in the processor's exit (`UVM_VMM_READ_NOW`) | 0.2 | 3.15 | measured alone, 3 of 3 rounds, `501.log`; whether it adds up with the first is still open |
| 512 MB of page structs at the start and a smaller hash table: 2,800 pages fewer | 0.2 | 2.95 | estimate |
| 2,048 disk buffers instead of 21,000: 2,000 pages fewer | 0.15 | 2.8 | estimate |
| Kexts that a VM never uses left out: 1,500 pages and their headers | 0.2 | 2.6 | estimate, 0.3 to 0.4 measured without the first step |
| What process 1 and the agent read, asked for in advance | 0.2 | 2.4 | estimate |
| A smaller signature for the library cache | 0.15 | 2.25 | estimate |
| Fewer exits for timers and messages between processors | 0.1 | 2.15 | estimate |

**2.5 s is within reach, but only if about two thirds of the 1.0 s that is still an estimate comes true.** Nothing else on the path is as large as these. If they fall
short, what's left is a smaller collection built for the VM, and fewer programs between process 1 and the agent's answer (0.27 s).

Why fewer pages still count with the first step: the Mac's hypervisor hands out first uses at nearly the same pace whoever asks. One processor alone gets 7,000 to 8,700 pages a second, three together
7,200 to 9,600, all four 9,600 to 13,800 (`trace-prof-1`, `trace-ahead-prof`), so most of it runs one after the other. While the others work, each first use of the kernel's own
processor takes 0.35 ms instead of 0.12. The kernel needs some 12,800 pages before it starts the other processors, about a second at the best pace, and every page fewer saves some 0.08 ms.
Using the pages on the host's side first doesn't help (`prefault` in `docs/boot-decisions.md`), so the time goes into the guest's mapping, not into finding
the memory. Mappings of 2 MB would, but each of the three starts with them lost its Mac.

### Everything that needs fewer pages, together

`505-lost3.log` and `505.log` on `vmm-logs/51620132560-kernel`, starts that took turns on two Macs. Seconds from the start of our VMM to the first command's answer:

| | First Mac, 3 rounds | Second Mac, 4 rounds | Median of 7 |
|---|---|---|---|
| Full set | 4.82, 6.08, 5.31 | 6.88, 5.56, 4.89, 4.60 | 5.31 |
| The same without 132 kexts, fixups done by the VMM (`kexts+link`) | (another set of rounds: 5.17, 5.11, 3.61) | 4.60, 4.62, 4.34, 4.40 | 4.60 |
| Everything (`most+link`) | 3.74, 3.62, 4.39 | 3.29, 6.61, 3.21, 3.28 | **3.62** |

Everything is: `kexts+link`, 512 MB of page structs at the start, an eighth of the page buckets, `nbuf=2048`, reads of 256 KB at a page fault, `UVM_VMM_READ_NOW=128`,
`UVM_VMM_FAST_IPI=1`, and the rest of the page structs 5 s later by a thread that gives way. The one slow start of 6.61 s was slow in every stage from the root disk on, not in one
place. The agent answers 0.1 s before the first command does. The memory setup shrinks from 1.8 to 0.9 s, the start of BSD from 1.0 to 0.4.

### The product's setup, with layers

`512.log` and `509.log` on `vmm-logs/51641235054-kernel`, one quick Mac, `sets/product.txt`, vmnet, from the start of our VMM to the first command's answer. The set before took 3.32, 2.91 and 2.91 s there.

| Extra disks | First command, s |
|---|---|
| None waited for | 1.92, 1.99, 2.73, 2.80 |
| One layer, `uvm.layers=1` | 2.08, 2.47 |
| Two layers, `uvm.layers=2` | 2.23, 2.60 |

An ordinary Mac, `513.log`, taking turns: 2.99 and 2.63 s against 7.93 and 5.54 for the set before. `vmm/tools/hostspeed.c`, right before each start, gave 44 to 52 ms of arithmetic and 1.6 to 2.35 µs
for the first use of a page there; on the quick Mac 36 to 38 ms and 1.35 to 1.9 µs.

A start that waits for a layer that never comes gives its first command after 15 s (`509-lost2.log`): the agent holds commands back for up to 13 s.

The disk image with hashes for the code only and a shorter list of what to read in advance (`c4df134`), against the one before, taking turns on another ordinary Mac (`513.log` on
`vmm-logs/51657793070-kernel`): 2.49, 2.59, 2.83, 2.84, 4.00, median **2.83**, against 2.74, 2.94, 3.03, 3.07, 3.72, median 3.03; quicker in four of five rounds, and 17,569 first uses of a page instead of 19,534.

### Four more cuts, and what the start waits for

`515.log` on `vmm-logs/51657793070-kernel`. Pages as below; then five rounds of all four against the product's set, on a Mac that went from quick to slow meanwhile (38 to 54 ms).

| On top of the product's set | Pages | First command, s, one start |
|---|---|---|
| Nothing | 17,569 | |
| Page tables that `vstart()` zeroes, left as they are (`UVM_VMM_FRESH_TABLES=1`) | 17,489 | 2.41 |
| The start's own code kept (`UVM_VMM_KEEP_KLD=1`), without its 80 messages to every processor | 17,651 | 2.37 |
| Two log buffers per processor (`lq_nslots=2`) | 17,308 | 2.25 |
| 256 MB of page structs at the start (`UVM_VMM_LOWMEM=256`) | 16,438 | 3.48 |
| All four | 16,319 | 2.86; then 2.55, 2.93, 3.12, 3.23, 3.61 against 2.21, 2.79, 3.28, 4.77, 6.06 |

No clear gain: median 3.12 against 3.28. In the trace (`514.log`) `removeKextBootstrap()` hides the reason. While it gives the start's code back, AppleRTC reads the VM's clock chip: about 1,500
bytes, two exits each, 990 of them the register that says whether an update is under way. `IOKitInitializeTime()` waits for that driver (`IORTC`) right after, so without the first the start waits for the second.
`UVM_VMM_CLOCK_LATER=1` takes that wait out, and process 1 sets the time from `uvm.clock`. BSD's own setup comes next, 0.3 s in a row on one processor, most of it first uses: disk buffer headers 0.08,
network buffers 0.08, name cache 0.04.

All that together, `cut` in `trace.sh`: no wait for the clock, the start's own code kept, two log buffers per processor, 1 MB for the state after a panic not zeroed (`UVM_VMM_FRESH_PANIC=1`),
64 MB for network buffers (`mbuf_pool=64`) and 1,024 disk buffers. `521.log` on `vmm-logs/51671074067-kernel`, a slow Mac (49 to 56 ms, 2.0 to 3.3 µs), taking turns:

| | First command, s | Median | Pages |
|---|---|---|---|
| The product's set | 3.88, 3.28, 3.99, 5.74, 4.81 | 3.99 | 17,318 with the clock's wait out |
| `cut` | 3.54, 3.44, 3.39, 3.66, 3.69 | **3.54** | 16,780 |

Where it comes from: between the fourth processor and the disk buffers, where the start's code goes back, the product's set takes 0.35, 0.52, 0.91, 1.22 and 1.36 s, `cut` 0.21 to 0.26 each time. The slow
starts of the product's set are slow there. The time in the VM is right (`date` and `kern.boottime` within the second).

### The kernel that is ready from the last start

Before the kernel runs, our VMM copied the collection (0.07 to 0.09 s on a quick Mac), then shortened, fixed up and changed it (0.05 to 0.06), the same way each time. `UVM_VMM_READY=FILE` keeps what comes out,
51 MB, and the next start maps the file privately in place of that memory (`firmware/ready.c`). The file's key holds everything that the content depends on; another collection, setting or VMM makes it again.
`523.log` on `vmm-logs/51671074067-kernel`, a Mac with 37 to 43 ms and 1.5 to 3.7 µs, taking turns:

| | First command, s | Median | From the start of the VMM to the prepared kernel, s |
|---|---|---|---|
| The product's set | 6.86, 3.42, 3.20, 4.25, 3.01 | 3.42 | 0.22, 0.19, 0.18, 0.48, 0.19 |
| With the kept kernel | 4.07, 2.90, 2.95, 2.67, 2.82 | **2.90** | 0.05, 0.07, 0.04, 0.05, 0.05 |

### Page tables for memory that nothing uses

The region for the library cache is 32 GB less 32 MB. For process 1, `pmap_nest()` makes one page of tables for each whole GB of it, but one for each 2 MB of what's left: 496 pages, one after the other, 0.06 to 0.1 s.
The cache and its largest slide end within 9 GB. `UVM_VMM_WHOLE_NEST=1` ends the region after 31 GB: 15,848 first uses of a page instead of 16,780 (`524-lost2.log`, one start). Half the page structs at the
start (`UVM_VMM_LOWMEM=256`) gives 15,258. With both and the kept kernel, one round on a quick Mac: 2.20 s, against 2.30 without the three and 2.54 for the product's set.
Without AppleRTC altogether the kernel stops before process 1.

### Everything new together, against the product's set

The four cuts and the smaller ones (`cut`), the shorter region and the kept kernel. `524.log` on `vmm-logs/51671074067-kernel`, an ordinary Mac (37 to 52 ms, 1.8 to 12.8 µs), taking turns:

| | First command, s | Median |
|---|---|---|
| The product's set | 2.96, 7.07, 3.09, 6.18, 4.65 | 4.65 |
| `new+ready` | 2.73, 2.93, 2.93, 3.33, 3.47 | **2.93** |
| The same with `UVM_VMM_LOWMEM=256` | 6.12, 2.88, 2.69, 4.63, 2.92 | 2.92 |

Quicker in five of five rounds; 0.2 s in the two rounds where neither start was slow. 256 MB of page structs save 600 first uses but no time, and the start was behind with them on another ordinary Mac
(`524-lost3.log`: 4.18, 4.14, 2.81, 2.44 against 3.30, 3.08, 3.46, 2.90), so they stay out.

Where the time goes now, one start with the VMM's samples on such a Mac (`trace-new+ready-p`, 2.70 s):

| From the VMM's start | s | What |
|---|---|---|
| 0 to 0.07 | 0.07 | The VMM; 0.003 of it for the kernel |
| to 0.26 | 0.19 | `vstart`: headers of the kexts 0.06, page tables 0.07 (their pages are used again later) |
| to 0.94 | 0.68 | Memory setup: page structs 0.26, allocation types 0.11, zeroing 0.09, `pmap_init` 0.05 |
| to 1.12 | 0.18 | I/O Kit, the drivers' lists |
| to 1.42 | 0.30 | Drivers, on all processors |
| to 1.88 | 0.46 | BSD; disk buffers 0.1, network buffers 0.04, name cache 0.03, some thirty others |
| to 2.55 | 0.67 | From process 1 to the agent's answer; the library cache's signature 0.25 |
| to 2.70 | 0.15 | The command |

No single stretch stands out any more. 24 drivers less than the product's list (`sets/runner.txt`) stops before the disk (`525.log`).

On a quick Mac (36 to 38 ms) there is no difference (`529-lost2.log` on `vmm-logs/51687036025-kernel`, in turns): product's set 2.18, 2.08, 2.05, 2.24, 2.09, median **2.09**; new set 2.08, 2.04, 2.15,
2.35, median 2.12; with `mbuf_pool=64` 2.14, 2.14, 2.46, 2.04, median 2.14. All 13 are under 2.5 s. The kept kernel is ready 0.10 s sooner there and has lost it by `pmap_init`.

### Fewer network buffers under load

`mbuf_pool=64` halves the ceiling of the pool (32,768 clusters instead of 49,152). `528.log` on `vmm-logs/51687036025-kernel`: 8 downloads of 400 MB at once from the Mac in 27 and 31 s with it, 31 s without; 40 of
20 MB in 9 and 10 s against 8; four uploads of 100 MB at once with the right SHA-256 both ways. 9 % of the pool is in use at the end. In the first VM on a fresh Mac a connection to the Mac itself takes 67 s
to come up, with the setting or without; `526.log` had put that down to the setting.

### A waiting processor that uses the pages first, on the new set

`UVM_VMM_AHEAD` with one processor, a slow Mac (50 to 57 ms), five rounds in turns (`533.log` on `vmm-logs/51707019342-kernel`): 4.72, 3.27, 3.61, 7.16, 4.82 s, median 4.72, against 3.74, 2.92, 5.28, 3.56, 4.15,
median **3.74**; slower in four of five. The memory setup takes as long as without (1.14 s against 1.10), and the start is behind from the disk on. The 0.7 s of `500.log` came from a set that used twice as many pages
before the other processors start. It stays out.

### Timers set only when they go off earlier

`UVM_VMM_LAZY_TIMER=1` keeps every timer on time (`519.log`) but saves nothing: on top of the new set, a slow Mac (48 to 55 ms), five rounds in turns (`527.log` on `vmm-logs/51687036025-kernel`), 4.26, 2.93,
3.26, 3.54, 7.02 s, median 3.54, against 3.31, 3.03, 4.29, 3.09, 3.70, median 3.31. The exits it saves are spread over four processors, and most of them run beside the path that decides the end. It stays out.

### What the smaller tables cost a long job

`511.log`, the same Mac, two starts each.

| | All disk buffers | 2,048 | 2,048, and process 1 raises `kern.maxnbuf` to 16,384 |
|---|---|---|---|
| First walk over all 66,422 files (`find / -ls`), s | 15.4, 15.4 | 15.8, 15.3 | 14.7, 16.2 |
| Second walk, s | 3.8, 3.8 | 7.0, 6.5 | 3.9, 3.7 |

The kernel makes buffer headers one at a time while it has fewer than `kern.maxnbuf`, so starting with few costs nothing once process 1 has raised the limit (`raise_buffers()` in
`vmm/guest/init.c`). An eighth of the page buckets makes reading a file that is in memory half as fast: 200 MB in 0.037 to 0.054 s instead of 0.018 to 0.035.

A quarter of the buckets instead of an eighth (`516.log` on `vmm-logs/51657793070-kernel`), five starts each on two ordinary Macs, 200 MB read from memory eight times in each: 0.030, 0.024, 0.034, 0.024, 0.037 s in the
middle with an eighth, 0.037, 0.035, 0.025, 0.034, 0.036 with a quarter; first command 2.43 to 4.71 s against 2.44 to 4.45. No difference in either, so an eighth stays.

Five programs that fill and lock 500 MB each at once (`517.log`): all five get it, 3,757 MB wired of 4 GB. The agent's next answers take 18.6, 17.2, 13.9, 7.1 and 9.7 s, then 0.2 s again: the VM comes back by itself.

### Pages that each change saves

First uses of a page up to the first command's answer, one start each on one quick Mac (`508.log` on `vmm-logs/51641235054-kernel`, `UVM_VMM_TOUCHED`, `vmm/tools/pages.py`). The host hands them out one at a time,
at 0.11 to 0.13 ms there, whoever asks, so this ranks the changes better than single times do. The times are from the same script and Mac, on which everything was quicker than anywhere before.

| On top of the full set | Pages | Saved | Worth at 0.12 ms, s | First command, s |
|---|---|---|---|---|
| Nothing | 26,699 | | | 3.21, 2.78 |
| Kexts left out and fixups done by the VMM (`kexts+link`) | 24,285 | 2,414 | 0.29 | 2.65 |
| 512 MB of page structs at the start (`low`) | 25,074 | 1,625 | 0.20 | 2.86, 3.11 |
| 2,048 disk buffers (`buf`) | 25,253 | 1,446 | 0.17 | 3.22, 2.61 |
| An eighth of the page buckets (`hash`) | 25,694 | 1,005 | 0.12 | 3.15, 2.68 |
| Freed pages first: `colors=1 clump_size=2` (`reuse`) | 26,016 | 683 | 0.08 | 3.52 |
| Everything but the last (`most+link`) | 19,773 | 6,926 | 0.83 | 3.56, and 2.22, 2.90 in the next script |

`UVM_VMM_PAGES_LATER=0` instead of 5000 isn't comparable: it counted 33,962 on a slow Mac on which the full set's put-off setup had begun as well (31,638).

### On a physical Mac

**0.95 s by the table's last column, an estimate with a wide margin, 0.7 to 1.5: nobody has measured one.** How it's made: each first use taken out at the 0.12 ms it costs here
and put back at 0.005, each other exit at 0.003 instead of 0.02 to 0.04, each disk request at 0.15 ms instead of 2.2, and the computing as it is.

No fixed wait is in the way. The trace has no timer that the path waits for, and the source has none on this route either: 0.1 ms after the reset of each of three processors
(`i386_start_cpu`), a look every 0.1 ms whether they run (`mp_wait_for_cpu_up`), and long time limits (30 and 60 s for the platform's drivers and the root disk) that end as soon as the thing is there. What stands in the way of 1 s, largest first:

| Piece | s | How to cut it |
|---|---|---|
| Process 1 to the agent: signature of the library cache, hashes, some 190 requests, loading programs | 0.17 | smaller signature, requests in advance, an agent that needs no library cache |
| The agent's five processes, network card, data disk | 0.12 | answer first, the rest beside it |
| The VMM: copying 66 MB, shortening the lists, tables | 0.08 | a prepared collection on the disk, mapped instead of copied |
| Self tests and the first drivers | 0.07 | no FIPS tests if a boot argument allows it |
| Processors and platform drivers | 0.07 | fewer drivers |
| The first command | 0.07 | the agent starts it without a shell |
| Everything else in the kernel, 12 pieces | 0.37 | none above 0.05 |

`UVM_VMM_READ_NOW` helps there too, but little: 270 requests, each without waking a second thread, some 0.01 s. `UVM_VMM_AHEAD` should bring next to nothing there.

## The target: 1 s on GitHub's slow Macs

Set on 25 December, lowest priority. It counts from the start of our VMM to the first command's answer, as the median of the slow Macs (44 to 57 ms in `hostspeed.c`), with the worst start beside it. Today that is 2.9 to 3.7 s.

Where one start of 2.70 s goes there (`trace-new+ready-p` on `vmm-logs/51671074067-kernel`, `vmm/tools/exits.py`, in ms). An exit takes 0.10 ms from the guest's side, whatever it is for. The columns are the exits of the busiest
processor at 0.10 ms each; what it does beside the path counts too, so the clock chip's reads in "Ports" are more than the start waits for.

| | All | First uses of a page | Timer | Ports | Interrupts, `cpuid`, others | Computing | Nobody busy |
|---|---|---|---|---|---|---|---|
| Our VMM, with the kernel kept from the last start (0.20 s without) | 73 | | | | | 73 | |
| The kernel, to process 1 | 1,603 | 817 | 74 | 229 | 87 | 324 | 68 |
| Process 1, to its `main` | 155 | 117 | 12 | 0 | 10 | 2 | 11 |
| Process 1, to the agent | 337 | 102 | 67 | 19 | 40 | 52 | 54 |
| The agent, to its answer | 377 | 177 | 30 | 6 | 28 | 117 | 17 |
| The first command | 154 | 33 | 12 | 0 | 4 | 74 | 27 |
| **Together** | **2,700** | **1,246** | **195** | **254** | **169** | **642** | **177** |

What each part may cost for 1 s, and the changes that get it there. All but the first are **estimates**:

| | Change | Now | May cost | |
|---|---|---|---|---|
| 1 | Memory in 2 MB pages from a process that took them early (`uvm-mem`, [FIRST-USE.md](FIRST-USE.md)) | 1,250 | 100 | measured: 1.00 to 1.16 s to the first command against 2.14 to 2.39 on an average Mac with `uvm-mem`; 0.96 to 1.39 against 1.73 to 1.88 on a quick one with the VMM's own blocks. Not tried on a slow Mac |
| 2 | Process 1 answers the first command itself. The agent, network, services and other disks come up beside it | 710, less the first uses in it | 100 | dropped in this form: a real start nearly always has layers to mount first. One static program for process 1, `uvm-init` and the agent would save the starts of two programs |
| 3 | Our VMM does the kernel's early work ahead, from the kernel's file and the settings: the kext headers, page tables, sorted types, page structs. `uvm-mem` can keep the result, which holds nothing of a VM that ran | 200 + 324 | 30 + 200 | done so far: the places to change in the kernel are found in 7 ms, not 18 (Linux), and `UVM_VMM_SLIDE=0` leaves out a walk over the kexts' headers (20 of 20 starts of our own kernel on Linux, no time saved there: 406 against 408 ms, but it has few kexts). Page structs made by the VMM would save 0.06 s at most, for a high risk: not planned |
| | Smaller: one exit for a timer instead of three, no reads of the clock chip (some 1,250, two exits each) | 450 | 150 | `UVM_VMM_LAZY_TIMER` and `UVM_VMM_CLOCK_LATER` cut the numbers but saved no time on their own |
| | Everything else | 350 | 350 | |
| | **Together** | **2.7 s** | **0.9 to 1.2 s** | |

A traced start of 1.21 s with `uvm-mem` on the average Mac (`544`, `trace-new+kept`) shows what is left:

| | ms | What to do |
|---|---|---|
| Our VMM | 160 | 138 of it until the collection is in memory. Mapping isn't what costs: 32 blocks take 0.2 ms (`hvmap steps`, `547`), and the file 10 to 14 ms. Trimming the kext list takes 30 to 50 ms on one thread meanwhile |
| The kernel, to process 1 | 651 | 150 of it every processor but one waited for that one to read the clock chip, in spite of `UVM_VMM_CLOCK_LATER=1`: the platform's driver asks a second time. A change that has the VMM answer works in our own kernel, but didn't find its place in Apple's (`546`: all starts were the same): there `clock_initialize_calendar` has no call to `PEGetUTCTimeOfDay`, most likely because the compiler put its few lines inside. `kcclock.c` handles that form, tested on Linux on code written like it; `551` tries it on Apple's kernel |
| Process 1 | 93 | |
| To the agent | 125 | |
| To its answer | 134 | |
| The first command | 39 | |

So 1 s is within reach as the median of the slow Macs, without room to spare. The worst start won't be under it: single starts there take twice the median for reasons outside our VM.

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
priority (95, and it never gives way), so a program on that processor waits. Worse, pages that are put off count as wired: **`mlock` fails right after the first command** (`EAGAIN`, `499.log` to `501.log`), so this must not become a default. `UVM_VMM_PAGES_PRIORITY=20` gives the work a thread of its own that does give way; not timed yet.

### What a real job feels of it, on GitHub's Macs only

One program that used 1.2 GB for the first time took **45 to 76 s** right after the start (`503.log` on `vmm-logs/51620132560-kernel`, four starts on one slow Mac): 0.15 to 0.25 ms for each 4 KB, or 16 to 27 MB a second.
Memory that has been used once is quick from then on. A job pays for the most memory it ever fills, files that the kernel keeps in memory included: some 40 to 60 s for each GB, so two to four
minutes of waiting for a build that fills a VM of 4 GB, whatever it computes. More processors don't help, since the first uses run one after the other. A physical Mac
should take about a second for the same 4 GB (0.005 ms a page, estimate).

What could help, from the public sources (none of it tried yet):

| | Helps? | Why |
|---|---|---|
| Smaller steps in `hv_vm_map`, 64 KB for example | no | It only notes the range. The page gets into the guest's tables at its first use, by `vm_fault`, 4 KB at a time whatever the range is |
| Memory that the VMM has used already, or locked | no | tried (`prefault`): the time goes into the exit and the guest's tables, not into finding the page |
| Mappings of 2 MB | yes | one exit instead of 512, but each of the three starts with them lost its Mac |
| The guest takes freed pages again before new ones | in part | It does so only for freed pages of which all 4 of a 16 KB block are free, sorted into 32 colours, and each processor keeps up to 8 MB of its own. The boot arguments `colors=1 clump_size=2` make that much tighter: being timed (`506`) |
| Using the memory while nobody waits | yes | A runner registers and then waits for its job. A small program of lowest priority can use the free memory once in that time and give it back; the kernel hands those pages out first. 3 GB take some 2 to 3 minutes, and every part done counts |
| Less memory filled | yes | an image without what the job doesn't need; the kernel's file cache is the largest part |

## What to cut, largest first

| | What | Gain here | On a physical Mac | Effort | Apple's kernel |
|---|---|---|---|---|---|
| 1 | The processors that wait use the pages first (`UVM_VMM_AHEAD`) | **0.7, measured** (3.11 against 3.81 s to the agent's answer) | next to nothing | done, off by default | yes, nothing changes in it |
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
| The VMM answers small disk reads in the processor's own exit instead of another thread (`UVM_VMM_READ_NOW`) | 0.2, measured (3.45 against 3.68 s, `501.log`) |
| No memory for the kernel debugger (`kdp_init`) | 0.03 |
| No crypto self tests (`fips_mode`), if a boot argument allows it | 0.03 |
| Sorted allocation types, done once in the loaded copy | 0.05 to 0.1 |
| `cpuid`: 230 exits | 0.02, not ours to change |
