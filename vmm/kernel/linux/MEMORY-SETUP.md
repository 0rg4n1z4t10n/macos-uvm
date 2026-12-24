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
| 14.6 | Setting the timer: read and write its vector, write the count, often the divider too. The scheduler does it at each thread switch (`running_timers_activate`, `timer_resync_deadlines`) | **`UVM_VMM_TSC_DEADLINE=1`**: one exit each, 4.5. Exists, not timed alone yet |
| 5.4 | 1.4 interrupts to other processors, four accesses each. Two of them read whether the last one is out | **`UVM_VMM_FAST_IPI=1`**: 2.7. Our APIC never has one waiting, so `lapic_send_ipi` can skip that; one byte in the loaded copy. In KVM: 1,004 APIC and other device accesses instead of 1,155 up to process 1 |
| 4.0 | The IOAPIC: masks and unmasks the line around each interrupt | **`UVM_VMM_VIRTIO_PIN=0`** with `-W`: none. The device then has no interrupt line and macOS takes its message interrupt |
| 4.1 | First use of a page | - |
| 2.3 | End of interrupt | - |
| 2.0 | Telling the disk, reading its interrupt status | the second one might go with the interrupt line |
| 4.6 | `hlt`, `pause`, the host's interrupts | - |

The three switches together: 18 of 37 exits, half of the time per request. They work for the whole boot, wherever threads wait for each other.
x2APIC would do more than the first two (its timer vector is kept in memory, an interrupt is one write), but two Macs were lost with it.

### Fewer requests

A page fault in a mapped file reads 32 KB around it (`preheat_min_bytes`, `osfmk/vm/vm_object.c:6688`), half of that from a disk that says it's an SSD.
The size grows only with a file that turns out to be used densely, up to `preheat_max_bytes`, 1 MB. **`UVM_VMM_SET=preheat_min_bytes=32768:262144`** reads 256 KB instead. Pages that nobody
uses cost no exit, because the VMM writes them from outside. The variable is also `sysctl kern.preheat_min_bytes`, so it can go back to
its old value once the VM is up. Worth trying 65536, 131072 and 262144. This one should help on a physical Mac as well, less so.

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
| 2 | `UVM_VMM_TSC_DEADLINE=1` | 0.2 to 0.4 s | a few ms | low |
| 3 | `UVM_VMM_SET=preheat_min_bytes=32768:262144` | 0.1 to 0.3 s | a little | low: more memory for the file cache |
| 4 | `UVM_VMM_VIRTIO_PIN=0` (with `-W`) | 0.1 to 0.2 s | a few ms | the disk doesn't attach, if AppleVirtIO wants an interrupt line |
| 5 | `UVM_VMM_FAST_IPI=1` | about 0.1 s | nothing | low |
| 6 | `UVM_VMM_LOWMEM=256` | 0.2 s without 1, less with it | nothing | 65 MB of it are the collection |
