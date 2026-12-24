# What the start waits for until the root disk is there

macOS 15 x86_64, direct boot. Marks: **[S]** read in public source, **[M]** measured in a Mac log of `vmm-logs/*`, **[I]** my inference.
XNU 11417.140.69, IOPCIFamily-681.140.3, IOStorageFamily-331, AppleFileSystemDriver-31. APFS, AppleVirtIO and AppleRTC have no
source; what stands here about them comes from the logs. PCI and ACPI in detail: [PCI.md](PCI.md).

## 1. In short

1. **APFS starts only once BSD's start has published `IOBSD`**, although its disk has long been ready. This is the largest wait in a row that needn't be one: up to about
   0.3 s. `UVM_VMM_EARLY_CLASSES=AppleAPFSContainerScheme` (`proposals/kcboot.diff`) takes the condition out of the kext list in memory. Not tried yet.
2. **virtio-blk shortens the 1 GB step but doesn't avoid it.** `UVM_VMM_PAGE_CHUNK=1` does, and saves about 0.35 s.
3. Until `IOBSD`, BSD's start does work that depends only on table sizes. Three of them can be set without changing the kernel (section 5).
4. In the VMM, the clock chip comes first, then the interrupt controller (PCI.md, section 6).

## 2. The order

| | Step | Starts when | Where |
|---|---|---|---|
| 1 | PCI set-up, then each device's driver on a thread of its own | the ACPI drivers are up | PCI.md |
| 2 | The disk's driver: `IOBlockStorageDriver`, one `IOMedia` for the whole disk | its PCI device is announced | IOBlockStorageDriver.cpp:192-260 [S] |
| 3 | Partition tables: GUID, FDisk, Apple and Xsan, **all four in turn**, then the best starts | the `IOMedia` is announced | `Info.plist`, scores 4000, 3000, 2000 [S]; Xsan closed [M] |
| 4 | An `IOMedia` per partition | the scheme has started | IOGUIDPartitionScheme.cpp:145-175 [S] |
| 5 | APFS's container on the partition, then its volumes | the partition **and `IOBSD`** | section 3 [M] |
| 6 | `/dev/disk*` (`IOMediaBSDClient`) | an `IOMedia` **and `IOBSD`** | `Info.plist`, `IOResourceMatch` [S] |
| 7 | `boot-uuid`, for which AppleFileSystemDriver waits; it names the root volume | `bsd_init` has come to `IOFindBSDRoot` | IOKitBSDInit.cpp:751-754 [S] |
| 8 | Mounting the root | the volume is named | bsd_init.c:886-900 [S] |

`bsd_init` itself waits in three places [S]: for the clock (`IORTC`) and the settings store (`IONVRAM`) in `IOKitInitializeTime`, right after the
buffer headers; in `IOFindBSDRoot` for everything that waited for `IOBSD` to have finished matching ("filesystems", says XNU's comment, IOKitBSDInit.cpp:701); and there for the root volume. Each has a limit of 30 s, so a missing
service costs half a minute and no error. `IOBSD` is published in `bsd_autoconf` (bsd_init.c:803), after the network's set-up and before
the interfaces.

There's no sleep on the way in the public parts [S]. The disk's reads are one block at a time: block 0 and 1 and the table for GUID, block 0 for FDisk and
Apple. The three schemes that find nothing cost a kext load (Xsan) and a few reads each. `UVM_VMM_DROP_DRIVERS=com.apple.driver.AppleXsanScheme` takes one out.

## 3. APFS waits for BSD

Seconds in the profiled starts of run 51563408947 [M]:

| Start | Disk driver done | `IOBSD` published | APFS container starts | Root named | Idle in between |
|---|---|---|---|---|---|
| "image" | 10.28 | about 11.00 | 11.12 | 11.48 | 0.7 |
| "apple" | 6.19 | about 6.68 | 6.76 | 7.03 | 0.5 |
| "quick" (1 GB step in the way) | 5.74 | about 4.29 | 5.83 | 6.68 | none: the disk was late |

`IOBSD` is taken from the first sample in `dtrace_postinit`, the call after `bsd_autoconf`. With serial output the same shows in every start that has the lines:
in 61 of 61, in 12 runs and with BSD's start anywhere between 5 and 65 s, APFS's first line comes after the first line of another driver that waits for `IOBSD`, median 0.15 s
later, never before it. BSD then waits a median 0.39 s for the root volume. So the condition is either in APFS's entry in the kext list (`IOResourceMatch`)
or in its code [I]. `collection/kclist.py KC` on a Mac now prints which drivers have it.

If it's in the list, the VMM can take it out for APFS's container class alone. Then the container, its 33 MB of buffers (65 to 183 ms, nearly
all of it zeroing) and the first read of its metadata run while BSD sets up its tables. Everything that makes device nodes keeps waiting, because devfs isn't there before `vfsinit`.

Risk: APFS might use something of BSD that isn't ready. Then it fails or panics at once and always, which a few starts will show.
More than one class can be given, with commas. Don't give `IOMediaBSDClient` or other `*BSDClient` classes.

Changing our own kernel to publish `IOBSD` earlier isn't a way: network drivers wait for it too, and would attach before `dlil_init` then [I].

## 4. The 1 GB step

With `delay_above_gb=1`, the first driver that asks for contiguous memory gets 1 GB of put-off pages set up first, if less than 1 GB is free
(vm_resident.c:1783). XNU does this on every contiguous request while pages are put off, whether or not it could be met without [S].

| Virtual disks | Page step | Buffer headers done until root named, seconds [M] |
|---|---|---|
| AHCI | 1 GB | 1.56, 1.47 |
| virtio-blk | 1 GB | 0.84, 0.87, 0.90, 0.91, 0.96, 1.07, 1.41 |
| virtio-blk | 16 MB (`UVM_VMM_PAGE_CHUNK=1`) | 0.54, 0.61, 0.65, 0.71 |
| Nothing put off | - | 0.50, 0.60 |

Run 51581846145, silent. All four with small steps are faster than all nine without; the sum of the start varied too much there to show it.
The virtio transport's queues are larger than a page, and a contiguous request is how the public allocator serves that [I].

Less memory below 4 GB (`UVM_VMM_LOWMEM`) avoids the step only for requests that name a limit below 4 GB: the first put-off page is then above it,
and XNU gives up after that one page (vm_resident.c:1770). A request without a limit still gets the 1 GB. Checked with our kernel, 4 GB,
`tests/contiguous-unchanged.patch`, one page asked for; pages set up by the request:

| `delay_above_gb=1` and | Limit 4 GB | No limit |
|---|---|---|
| `max_valid_dma_addr=512` | 262,145 | 262,145, if it comes first |
| 512 MB below 4 GB | 1 | 262,145 |

Which kind AppleVirtIO asks for can't be seen from here. `UVM_VMM_WATCH=vm_delayed_count` on a Mac would show it.

With `UVM_VMM_PAGE_CHUNK=1` it was one page in all four cases (uvm-vmm with KVM, run 51589846307). So keep it with either.

## 5. BSD's tables

From the buffer headers to `IOBSD` took 0.2 to 0.6 s in the profiles [M]. The parts:

| | ms on a Mac | Grows with | Setting | Price |
|---|---|---|---|---|
| Wait for the clock's driver | 0 to 130 | port reads | the VMM's clock, PCI.md | - |
| Network buffers (`mbinit`) | 86 to 141 | the pool: 1/64 of it, twice, is filled at once | `mbuf_pool=32` (MB, instead of 96) | the most memory the network can have |
| Name cache (`vfsinit`) | 35 to 80 | the number of vnodes | `/defaults`: `kern.maxvnodes=20000` instead of 66,560 | files fall out of the cache sooner; `sysctl kern.maxvnodes` raises it later and resizes the table |
| File events (`fsevents_init`) | 26 | the number of events | `/defaults`: `kern.maxkfsevents=512` instead of 4,096 | events get lost sooner; nobody listens without fseventsd |
| DTrace (after `IOBSD`) | 18 to 40 | - | `dtrace_kernel_symbol_mode=0` | no kernel function probes |

`/defaults` is a node of the device tree that XNU asks for some sizes (`PE_get_default`). kcboot writes it from
`UVM_VMM_DEFAULTS="kern.maxvnodes=20000 kern.maxkfsevents=512"` with `proposals/kcboot.diff`. Our kernel took all of them
and passed the memory test with them. In uvm-vmm with KVM they save nothing that can be measured: 335 to 336 ms instead of 338 with one processor, 276 to 280 instead of 277 with
four, 11 to 14 and 7 to 9 of 20 rounds faster (run 51588061407). There the first use of memory is nearly free. On GitHub's Macs it isn't, so only a Mac can say what they're worth.

The Mac figures above are single profiles with other work going on at the same time, so take them as an order of magnitude.
While APFS waits for `IOBSD`, each of the first four counts in full; once it doesn't, only as far as BSD is later than the disk.

## 6. What to try on a Mac, in this order

1. `kclist.py` on the collection: is `AppleAPFSContainerScheme` among those that wait for `IOBSD`?
2. If it is: `UVM_VMM_TRIM=1 UVM_VMM_EARLY_CLASSES=AppleAPFSContainerScheme` against the same without, and the stretch from `nbuf_headers` to `rootvp`, not the sum.
3. `UVM_VMM_PAGE_CHUNK=1` as a default.
4. The settings of section 5 together, then without `mbuf_pool`, with a download as the check.
5. The clock with 128 bytes (PCI.md, rank 2).
