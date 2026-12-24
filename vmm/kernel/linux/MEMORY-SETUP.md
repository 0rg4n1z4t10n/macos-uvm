# Memory setup and process 1's start: exits, not work

What still takes 1.1 s in memory setup and 1.2 s from exec to `main` with the default settings of 24 December 2026, and what Apple's
shipped kernel can get. From the public source (`xnu-11417.140.69`), our Linux build, and one profile of Apple's kernel on a GitHub Mac:
`prof-best.txt`, `spans-best.txt` and `order-best.txt` on `vmm-logs/51581846145-kernel`, a slower Mac where the first command came after 7.2 s.
The disks were on APFS. "Not tried" means on a Mac.

**The kernel hardly computes there.** Of 9.2 s that its processors weren't idle in that boot, some 110,000 exits at 70 to 100 µs each explain nearly
all. The VMM's own part is 1 to 5 µs of each; the rest is the way out of the guest and back, because GitHub's Macs are VMs themselves.
On our KVM machines the same kernel needs 0.1 s for its whole start once memory comes in 2 MB pages. So everything here goes by the
number of exits. **On a physical Mac an exit should cost a few µs, and most of these gains should vanish.** Nobody has measured that yet.

## Memory setup: 10,000 first uses of a page, one after the other

From the kernel's entry to `kernel_bootstrap_thread`, 0.4 to 1.6 s in that boot: 10,079 exits, 9,995 of them the first use of a 4 KB page
(39 MB). One processor does it all; the other three wait to be started.

| Seconds | What | Pages used first | What can shrink it |
|---|---|---|---|
| 0.35 | One struct of 56 bytes per page, for the first GB (`pmap_startup`) | about 3,500 | `UVM_VMM_LOWMEM=512` halves it, 256 halves it again. The limit of `delay_above_gb` is 1 GB, and only memory below it counts |
| 0.25 | `__bzero`: page tables, zones, stacks, log buffers | about 2,500, a guess from the time | about 40 allocations, none above 2 MB |
| 0.18 | The table that finds an object's pages (`vm_page_bootstrap`) | 1,280 | `UVM_VMM_SET=vm_page_bucket_count=131072` makes it 0.6 MB. Two boots on a Mac showed nothing |
| 0.10 | `kalloc_type_view_init_fixed`: sorts the kernel's allocation types by name, so it reads all of these names | part of the collection | - |
| 0.10 | The collection's headers and `cpuid` | 260 | - |
| 0.04 | `pmap_init`, after the byte that skips its zeroing | 350 | - |

Each of these is small now, and moving one behind process 1 only moves its exits. What is left to use is the other three processors.

### The waiting processors use the pages first

`UVM_VMM_AHEAD=LIST` (`proposals/vmm.diff`, `src/lib/ahead.c`): until the kernel starts processors 1 to 3, they run a loop of ours that
does `lock orl $0` on one page after the other, in the order in which the kernel will need them. Memory doesn't change by that, whoever
else writes there. The list comes from an earlier boot of the same collection with the same memory: `UVM_VMM_TOUCHED=LIST` writes it. When the
kernel starts a processor, the loop ends within one page, and the processor goes through a reset.

- No additional virtual processors, unlike the firmware branch's `UVM_VMM_MEM=warm`, which never got past Hypervisor.framework's checks and was dropped.
  These processors exist anyway and start at the reset vector, as they do with firmware. The code sits in 64 KB below 4 GB, where a boot ROM would be.
- The collection's pages are in the list too, and the loop starts while the VMM still copies the collection. In that boot this took 0.16 s,
  enough for about 5,000 pages with three processors.
- In KVM with 4 KB pages, 4 processors, 4 GB, 20 rounds in rotating order: a median of 76 ms less of 274 and 118 less of 404, from the kernel's entry to process 1 on two
  machines (runs 51606633116, 51607613323), each time 20 of 20 rounds faster.
  With 2 MB pages there is nothing to gain 3 and 10 ms. The memory test passed 18 of 18.
- **Not known: whether exits of several processors run side by side on a nested Mac.** KVM's don't fully: the first processor got slower
  where all four asked for pages at the same time. The firmware branch lost two Macs in a loop of first uses in an
  otherwise empty VM, so this may lose one too.
- Expected on a quick GitHub Mac: 0.4 to 0.7 s of the 1.09, and some of the 0.67 up to BSD's buffers, if they do run side by side.

## Process 1's start: 37 exits per disk request

3.6 to 4.6 s of that boot lies between exec and `main`: 427 disk requests, 15,800 exits, one processor busy at a time. Per request:

| Exits | What | Without it |
|---|---|---|
| 14.6 | Setting the timer: read and write its vector, write the count, often the divider too. The scheduler does it at each thread switch (`running_timers_activate`, `timer_resync_deadlines`) | **`UVM_VMM_LAZY_TIMER=1`**: next to none, see below. `UVM_VMM_TSC_DEADLINE=1`, one exit each, stays off for now |
| 5.4 | 1.4 interrupts to other processors, four accesses each. Two of them read whether the last one is out | **`UVM_VMM_FAST_IPI=1`**: 2.7. Our APIC never has one waiting, so `lapic_send_ipi` can skip that; one byte in the loaded copy. In KVM: 1,004 APIC and other device accesses instead of 1,155 up to process 1 |
| 4.0 | The IOAPIC: masks and unmasks the line around each interrupt | **`UVM_VMM_VIRTIO_PIN=0`** with `-W`: none. The device then has no interrupt line and macOS takes its message interrupt |
| 4.1 | First use of a page | - |
| 2.3 | End of interrupt | - |
| 2.0 | Telling the disk, reading its interrupt status | the second one might go with the interrupt line |
| 4.6 | `hlt`, `pause`, the host's interrupts | - |

The three switches together: some 22 of 37 exits, more than half of the time per request. They work for the whole boot, wherever threads wait for each other.
x2APIC would do more than the first two (its timer vector is kept in memory, an interrupt is one write), but two Macs were lost with it.

### The timer: who sets it, and why it can stay as it is

Each time a processor switches from idle to a thread or from one thread to another, `thread_dispatch` gives the thread its 10 ms and sets the APIC's timer to
their end (`osfmk/kern/sched_prim.c:4015-4024`): three exits. At each switch to idle, `running_timers_deactivate` turns the timer off: four.
A disk request makes two or three threads run for a moment, on two processors, so that is 4.5 settings, and nearly all of these timers never go off.
No boot argument or variable changes this.

`UVM_VMM_LAZY_TIMER=1` puts two small functions in front of the kernel's own, by the table `rtc_timer_lapic` that holds them:

- If the timer is already set and goes off no later than now asked for, it stays. The kernel then gets its interrupt early, finds nothing due,
  and sets the timer again (`timer_intr`, `timer_resync_deadlines`). So a busy processor sets it about once in 10 ms.
- Nothing turns it off. An idle processor gets one needless interrupt at most.
- A timer is never late by this. One that's due within 100 us counts as not set, in case it goes off a little early.
- 133 bytes go into the unused end of the kernel's text, 512 into that of its data. Without room, symbols or the expected pointers the kernel
  stays as it is, and the VMM says so. Whether Apple's kernel has the room shows at the first start.

On our kernel, 4 processors, up to process 1 and without any disk (run 51610711950): 583 accesses to devices instead of 1,110 with 4 KB pages, 522 instead of 1,018 with 2 MB pages. The
time doesn't change there, since an exit costs KVM only 1 to 2 us. 15 of 15 starts with 1, 2 and 4 processors
passed the memory test and process 1's waits; how exact these waits are wasn't measured.

### Fewer requests

A page fault in a mapped file reads 32 KB around it (`preheat_min_bytes`, `osfmk/vm/vm_object.c:6688`), half of that from a disk that says it's an SSD.
The size grows only with a file that turns out to be used densely, up to `preheat_max_bytes`, 1 MB. **`UVM_VMM_SET=preheat_min_bytes=32768:262144`** reads 256 KB instead. Pages that nobody
uses cost no exit, because the VMM writes them from outside. The variable is also `sysctl kern.preheat_min_bytes`, so it can go back to
its old value once the VM is up. Worth trying 65536, 131072 and 262144. This one should help on a physical Mac as well, less so.

### What the first programs read, and fetching it all at once

On the HFS+ base with the static process 1, from `warm.txt` in the logs of run 51600237646: 15.9 MB up to the first command, in 69 ranges of 7 files, in this order: `dyld` (0.6 MB), `uvm-init` (0.1), the
cache's signature (3.6), 48 ranges of the library cache (9.1, most of them 60 to 140 KB), 11 of its second file (1.8), `uvm-net`, the shell (0.5). At 32 KB per page fault that is up to some 400 requests.

- **Another layout of the image doesn't help.** A request never spans two files, and inside the cache the kernel asks by the
  cache's own offsets. The files are in one piece each already.
- **Reading ahead in the VMM doesn't help on GitHub**: the host has the image in its file cache, and the time goes into the exits around each request.
- **What helps is that the guest asks once for much.** `pid1.c` has three helpers that `pread` the list in pieces of 64 KB: up to 284 requests, each with a wait, a
  copy that nobody needs, and two switches between threads.
- `fcntl(fd, F_RDADVISE, &(struct radvisory){offset, count})` instead (`bsd/sys/fcntl.h:540`): the kernel starts the reads and returns without waiting or copying
  (`advisory_read_ext`, `bsd/vfs/vfs_cluster.c`, asynchronous, up to 1 MB per request, 512 KB on an SSD). Process 1 can do that itself, without helpers: 69 calls, about 75 requests, most of
  them under way before `uvm-init` runs. Whoever needs a page that's still on its way waits for just that one.
- Ranges with less than 256 KB between them can become one. Pages that nobody uses cost the guest no exit.
- The files should stay open until `uvm-init` runs. That HFS+ takes this call, as its own code hands it to `advisory_read`, is from memory of Apple's `hfs` source, not looked up.

`preheat_min_bytes` covers what isn't in the list, so both can be on.

### The library cache's signature

`fcntl(F_ADDFILESIGS)` reads the 5.7 MB signature through the file cache and copies it into memory of the kernel's own
(`ubc_cs_blob_allocate`). Together that's some 2,900 first uses of a page. On a slow Mac it took 0.45 s: 0.19 for zeroing the kernel's copy, 0.20 for copying,
and 0.02 for the one part that is about security, hashing the code directory.

- Smaller signature: hashes only for the code and 20 bytes each (`CACHE_HASHES=code`, `resign.py` on the first process's branch). It takes the same
  path through the kernel, so no check is off for anybody.
- No signature at all: only with `cs_enforcement_disable` or the like, which counts for every program. No.
- Bigger hashed pages, for a shorter list of hashes: the kernel refuses anything but 4 KB on Intel (`bsd/kern/ubc_subr.c:369`).
- Reading past the file cache: `vn_rdwr` with a kernel address always goes through it (`kern_descrip.c:4051`).
- Process 1 that doesn't need the cache: static, as the first process's branch has it. The cost then moves to the first program that isn't.

## What to try, best first

Expected on a quick GitHub Mac (first command after about 4.0 s), as guesses from the counts above.

| | Setting | Expected | On a physical Mac | Risk |
|---|---|---|---|---|
| 1 | `UVM_VMM_TOUCHED=LIST` once, then `UVM_VMM_AHEAD=LIST` | 0.4 to 0.8 s | next to nothing | the Mac gets lost; a processor doesn't come back from the loop in good order |
| 2 | `UVM_VMM_LAZY_TIMER=1` | 0.2 to 0.4 s | a few ms | low to medium: new code in the kernel's path for timers |
| 3 | `F_RDADVISE` in process 1, `UVM_VMM_SET=preheat_min_bytes=32768:262144` for the rest | 0.1 to 0.3 s | the same idea holds, less time | low: more memory for the file cache |
| 4 | `UVM_VMM_VIRTIO_PIN=0` (with `-W`) | 0.1 to 0.2 s | a few ms | the disk doesn't attach, if AppleVirtIO wants an interrupt line |
| 5 | `UVM_VMM_FAST_IPI=1` | about 0.1 s | nothing | low |
| 6 | `UVM_VMM_LOWMEM=256` | 0.2 s without 1, less with it | nothing | 65 MB of it are the collection |
