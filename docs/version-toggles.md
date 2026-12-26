# Which change works on which macOS

The fast start is made of some 40 changes ([boot-decisions.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-zzi2w0/docs/boot-decisions.md)). They were made on 15.8.3. This is what each of them does on every other version:
whether the version needs it to start, whether it only makes it faster, and where it can't be applied.

- `compat/toggles/toggles.tsv` is the list for programs: one line per change with the versions where it is on, how to set it and how to turn it off.
- `compat/toggles/results.jsonl` is what was found, one line per build. `compat/ci/toggles.sh` finds it again, `compat/ci/toggles-table.py` writes the list and the tables below from it.

**How it was looked at.** <!-- count -->186 builds from 10.8.5 to 26.7.5, read on Linux<!-- end --> machines with the VMM's own loader (`compat/ci/toggles-check.py`): each change is made by itself in the loaded copy of that version's kernel, and the memory is compared with
the kernel as it is in the file. Apple's code doesn't run there. What ran on GitHub's Macs, the first and the last version of each release, is in [guest-versions.md](guest-versions.md).

| In a cell | Means |
|---|---|
| **yes** | the version started on a Mac with it, and it was made in all of that release's versions |
| fits | its place is found in the kernel or the files, but no start on a Mac has shown it yet |
| no | its place isn't there |
| – | the version doesn't need it |
| **stops** | the version doesn't start with it |
| (12) | the entry in boot-decisions.md |

## In groups

<!-- groups -->
- **Every version, 10.8 to 26** (15): Machine ID and an empty settings store; The VMM starts the kernel itself, no firmware; The application firewall isn't loaded; The commpage's first write before its address is known; Silent serial line; No zeroing of zeros; An eighth of the page buckets; No wait for the clock's driver; The start's own code stays in memory; Quicker calls between processors; Our own process 1, without libraries; HFS+ root disk; Boot flags 0x49; Disk reads of 128 KB at once; What only the VMM does: timers (17), memory lined up (18), vmnet beside the VM (15), fewer stops (25), processors first (24), no exit at PAUSE (40), no screen (5), its own SMC (9), interrupt routes (41).
- **Most versions** (21): The VM shows an Ivy Bridge processor [10.8.5-10.12.6]; Disk on AHCI in place of virtio [10.8.5-10.15.7]; Network card e1000 in place of virtio [10.8.5-10.15.7]; Commands over a small shared disk in place of vsock [10.8.5-10.15.7]; Each VM writes to its own copy of the system disk [10.8.5-10.15.7]; Guest programs built for old systems, free space on the system disk [10.8.5-10.15.7]; Page records set up later [11.0.1-26.7.5]; Page records for 512 MB at the start [11.0.1-26.7.5]; Page records in 16 MB steps [10.14.6-26.7.5]; The rest of the page records 5 s on, by a thread that gives way [10.14.6-11.6.7,11.7-13.2.1,13.4-15.7.1,15.7.3-26.6.2,26.7.2-26.7.5]; Reads of 256 KB at a page fault [10.10.5-26.7.5]; 1,024 disk buffers at the start [11.0.1-26.7.5]; Two log buffers a processor [12.0.1-26.7.5]; No page tables for an unused region [12.0.1-26.7.5]; Symbol table left out [11.0.1-26.7.5]; Symbol table kept, not given back [10.8.5-10.15.7]; Shorter driver list [11.0.1-26.7.5]; Drivers left out that nothing here needs [11.0.1-26.7.5]; Name lookups without libnetwork [12.0.1-26.7.5]; Library cache with hashes for its code only [11.0.1-26.7.5]; The library cache's signature in two parts [11.0.1-26.7.5].
- **A few versions** (2): Shared folders (Apple's virtio-fs driver) [13.0-26.7.5]; Our program may name the network card [14.0-26.7.5].
- **One release only** (2): No zeroing of the memory for a panic [15.4-15.8.5]; Files read ahead from a list for the build [15.0-15.8.5].
<!-- end -->

## Needed to start

<!-- boot -->
| Change | 10.8 | 10.9 | 10.10 | 10.11 | 10.12 | 10.13 | 10.14 | 10.15 | 11 | 12 | 13 | 14 | 15 | 26 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Machine ID and an empty settings store (13) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| The VMM starts the kernel itself, no firmware (12) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| The VM shows an Ivy Bridge processor | **yes** | **yes** | **yes** | **yes** | **yes** | – | – | – | – | – | – | – | – | – |
| Disk on AHCI in place of virtio (19) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | – | – | – | – | – | – |
<!-- end -->

## Starts without it, but something is missing

<!-- works -->
| Change | 10.8 | 10.9 | 10.10 | 10.11 | 10.12 | 10.13 | 10.14 | 10.15 | 11 | 12 | 13 | 14 | 15 | 26 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Network card e1000 in place of virtio | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | – | – | – | – | – | – |
| Commands over a small shared disk in place of vsock | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | – | – | – | – | – | – |
| Each VM writes to its own copy of the system disk | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | – | – | – | – | – | – |
| Guest programs built for old systems, free space on the system disk | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | – | – | – | – | – | – |
| Shared folders (Apple's virtio-fs driver) | no | no | no | no | no | no | no | no | no | no | fits | fits | **yes** | fits |
| Our program may name the network card (14) | – | – | – | – | – | – | – | – | – | – | – | **yes** | **yes** | **yes** |
| The application firewall isn't loaded | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| The commpage's first write before its address is known (48) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes**, 32 of 34 | **yes** | **yes**, 19 of 21 |
<!-- end -->

## Only faster

<!-- speed -->
| Change | 10.8 | 10.9 | 10.10 | 10.11 | 10.12 | 10.13 | 10.14 | 10.15 | 11 | 12 | 13 | 14 | 15 | 26 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Silent serial line (6) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| No zeroing of zeros (22) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes**, 25 of 26 | **yes** | **yes** | **yes** | **yes** |
| Page records set up later (20) | no | no | no | no | no | no | fits | fits | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| Page records for 512 MB at the start (42) | no | no | no | no | no | no | fits | fits | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| Page records in 16 MB steps (28) | no | no | no | no | no | no | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| The rest of the page records 5 s on, by a thread that gives way (29) | no | no | no | no | no | no | **yes** | **yes** | **yes**, 32 of 33 | **yes** | **yes**, 32 of 34 | **yes** | **yes**, 29 of 30 | **yes**, 19 of 21 |
| An eighth of the page buckets (42) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| Reads of 256 KB at a page fault (42) | no | no | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| 1,024 disk buffers at the start (46) | fits | fits | fits | fits | fits | fits | fits | fits | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| Two log buffers a processor (46) | no | no | no | no | no | no | no | no | no | **yes** | **yes** | **yes** | **yes** | **yes** |
| No wait for the clock's driver (46) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| The start's own code stays in memory (46) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| No zeroing of the memory for a panic (46) | no | no | no | no | no | no | no | no | no | fits from 12.4 | fits | fits | **yes** | fits |
| No page tables for an unused region (46) | no | no | no | no | no | no | no | no | no | **yes** | **yes** | **yes** | **yes** | **yes** |
| Quicker calls between processors (42) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| Symbol table left out (42) | no | no | no | no | no | no | no | no | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| Symbol table kept, not given back (21) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | – | – | – | – | – | – |
| Shorter driver list (23) | fits | fits | fits | fits | fits | fits | **stops** | fits | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| Drivers left out that nothing here needs (42) | no | no | no | no | no | no | no | no | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| Name lookups without libnetwork (38) | no | no | no | no | no | no | no | no | no | **yes** | **yes** | **yes** | **yes** | **yes** |
| Library cache with hashes for its code only (43) | no | no | no | no | no | no | no | no | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| The library cache's signature in two parts (47) | no | no | no | no | no | no | no | no | **yes** | **yes** | **yes** | fits | **yes** | **yes** |
| Files read ahead from a list for the build (43) | no | no | no | no | no | no | no | no | fits | fits | fits | fits | **yes** | fits |
| Our own process 1, without libraries (4) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| HFS+ root disk (30) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| Boot flags 0x49 (26) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| Disk reads of 128 KB at once (42) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
| What only the VMM does: timers (17), memory lined up (18), vmnet beside the VM (15), fewer stops (25), processors first (24), no exit at PAUSE (40), no screen (5), its own SMC (9), interrupt routes (41) | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** | **yes** |
<!-- end -->

## Why not everywhere

<!-- notes -->
- **The VMM starts the kernel itself, no firmware:** The only way in uvm; 10.15 and older are unpacked first.
- **The VM shows an Ivy Bridge processor:** These kernels stop at a processor they don't know. 10.13 knows that of GitHub's Macs; on Macs of 2020 10.13 to 10.15 need it too.
- **Disk on AHCI in place of virtio:** 10.8 to 10.11, 10.13 and 10.14 have no virtio disk driver; 10.12 and 10.15 have one, untried.
- **Commands over a small shared disk in place of vsock:** No vsock driver below 11.
- **Each VM writes to its own copy of the system disk:** No memory disks for the writable parts below 11.
- **Shared folders (Apple's virtio-fs driver):** The driver came with 13, so `-v` can't work before. On for every version that has it, though only 15 has shown it.
- **Our program may name the network card:** 13 and older have no such check.
- **The application firewall isn't loaded:** Up to 14 it holds back every UDP packet that comes in, so names don't resolve. 15 and 26 don't need it.
- **The commpage's first write before its address is known:** Against a rare panic.
- **Page records set up later:** 10.13 and older have no late page records.
- **Page records for 512 MB at the start:** Only of use with the row above.
- **Page records in 16 MB steps:** The same.
- **The rest of the page records 5 s on, by a thread that gives way:** The same.
- **Reads of 256 KB at a page fault:** The variable came with 10.10.
- **Two log buffers a processor:** The argument isn't known before.
- **No zeroing of the memory for a panic:** Memory for the state of all threads after a panic; 12.3 and older ask for it in another way.
- **Symbol table left out:** 10.15 and older are one file and not a collection; there `keepsyms=1` keeps the table where it is.
- **Symbol table kept, not given back:** In place of the row above.
- **Shorter driver list:** On 10.14.6 the list is whole on Linux, but the kernel stops at once with it on a Mac; cause unknown. 10.8 to 10.13 and 10.15 were never tried.
- **Drivers left out that nothing here needs:** 10.15 and older: only their entries could go, their memory stays.
- **The library cache's signature in two parts:** On for 14 too, whose neighbours have started with it. In 26 the compiler made something else of the same line of Apple's source, twice; the loader knows all three forms since 26 December, and 26.7.3 has started with it on four Macs.
- **Files read ahead from a list for the build:** mkbase.sh makes the list on a Mac for each build. Without a library cache there is nothing to list.
<!-- end -->

## What this showed

- **`UVM_VMM_FRESH_PANIC` did nothing on nearly all versions.** It looked for one number that only 15.4 to 15.8 have in that place. Apple's public source showed the two others, for 12.4 to 15.3 and for 26. With them it finds its place in every
  version from 12.4 on; it is on by itself only from 15.4 to 15.8, until a Mac has started the others with it.
- **10.8 to 10.15 can take more than uvm gives them.** `uvm-start` leaves every kernel change but two off there. `direct-boot.sh` means to do the same, but macOS's own bash (3.2) ignores `printf -v NAME ''`, so
  its defaults stayed on, and all eight releases passed three starts out of three with them.
- **A new macOS starts with the safe set.** The list ends at the newest version that was looked at. A later update of the same release gets what the newest one has; for a new release only the lines `boot` and `works` count, until `toggles.sh` has read its kernel.

## Next

1. `uvm-start`, `direct-boot.sh` and `uvm` read the list in place of their own checks of versions. The scripts that make bases (`hostbase.sh`, `base-spec.sh`) take `hashes`, `parts`, `lookups` and `own-copy` from it.
2. On Macs, version by version: the first command with the safe set against all that fits, in pairs.
3. Then where the rest of the time goes, per group.
