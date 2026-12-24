# The base image, made from Apple's recovery image

Everything here runs on the user's own Mac, on the recovery image that Mac already has or fetches
from Apple. Neither Apple's files nor the finished image go into this repository, its releases or
a registry.

## Build steps, in order

| Step | Command | Time on a GitHub Mac |
|---|---|---|
| 1. Get `BaseSystem.dmg` and make it a raw disk | `ci/get-basesystem.sh`, in an empty folder | seconds |
| 2. Build our guest programs | `make -C vmm/guest` | seconds |
| 3. Copy the system into a larger disk image | `repack.sh`, called by step 4 when `UNCOMPRESS` is set; made once and kept beside the source | about 70 s, once |
| 4. Change a copy of it | `PID1=uvm EARLY= JOB="agent net dns" UNCOMPRESS="System/Library/dyld usr/lib/dyld" ./mkrecovery.sh BaseSystem.cdr OUT.cdr FACTS.txt` | about 10 to 15 s |
| 5. Take the kernel out for the direct boot | `ci/vm-up.sh` with `KCBOOT=1` (into `boot.kc`, `boot-uuid`) | seconds |
| 6. Let our program name the network card | `guest/netkey.py boot.kc com.apple.security.uvm-names-network-interfaces`; `vm-up.sh` does it for `NETKEY=` | under a second |

Step 3 exists because `diskutil` can't enlarge Apple's own APFS container. The new container has
no APFS driver for firmware; that only matters for a boot through firmware, where `ci/vm-up.sh`
takes the driver from Apple's image (`apfsjs.py`). The volume has a new UUID, and Preboot's
folder is renamed to match.

Order inside step 4: unpack the library cache, sign it again, change launchd's job list, add our
files, put our program in launchd's place.

To store an image packed, on the user's own machines: `clearfree.sh OUT.cdr` first fills its free space with zeros (7 s). The raw
image is 3 GB with 0.9 GB free; packed it is 745 MB (`zstd -3`, 9 s) or 693 MB (`zstd -9`, 17 s). With Apple's own
packed library cache it was 782 MB, so storing it unpacked costs nothing in a download, and 0.4 GB on disk.

Step 3 also deletes the snapshot that `asr` leaves behind. It would keep every file replaced in
step 4, which made the packed image 0.3 GB larger.

## What changes in Apple's files

In the guest image only; the Mac's own system is never touched.

| File | Change | Why | Leave it out with |
|---|---|---|---|
| `/System/Library/dyld/dyld_shared_cache_x86_64`, `.01` (and their maps) | stored unpacked, same content | process 1 starts 1.3 s sooner | `UNCOMPRESS=` |
| the same two files, signature and its length in the header | new ad hoc signature with 20-byte hashes (`resign.py`), 4.3 MB in place of 6.9 | 0.25 s, and less memory touched | `RESIGN=` |
| `/usr/lib/dyld` | stored unpacked, same content | every program starts with it | `UNCOMPRESS=` |
| `/sbin/launchd` | moved to `/sbin/launchd.apple`; our `uvm-pid1` in its place, which runs `uvm-init` | first command about 5 s sooner than with a trimmed launchd | `PID1=` |
| `/System/Library/xpc/launchd.plist` | recovery's own apps disabled, our agent (and with `JOB="agent net dns"` our network services) added as jobs | for the time after a hand-over to launchd | `KEEP=REGEX` leaves only the Apple jobs whose label matches; `DISABLE=.` none |
| kernel collection, a copy outside the image (`boot.kc`) | the two places where IONetworkingFamily asks for the entitlement to name a network card accept ours too; 80 bytes in unused space before that driver's code (`netkey.py`) | the network is ready 0.2 s after process 1's services start, not up to 9 s | `NETKEY=`; `uvm-net` then goes through configd |
| `/usr/local/uvm/` | new folder with our programs | | |

With `TRIM=1` (only for launchd as process 1) also: `apfs_boot_util`, `cc_fips_test` and
`BootCacheControl` become `/usr/bin/true`, `rc.temporaryDataVolume.sh` and `rc.cdrom.sh` become ours.
With `EARLY=1` a line that starts our serial shell is added to `rc.cdrom.sh`; our process 1 doesn't need it.

A changed system volume has no valid seal, so the guest runs with SIP off (`csr-active-config`
0xFEF). macOS's code signing checks (AMFI) stay on: everything of ours is signed ad hoc.

## Switches

`mkrecovery.sh`: `PID1`, `UNCOMPRESS`, `SIZE_MB` (3072), `RESIGN`, `JOB`, `TRIM`, `DISABLE`, `KEEP`, `EARLY`,
`SSHKEY` (an sshd host key and a public key for root), `INSPECT=0` (skip the report). Each is
described at the top of the script. Boot arguments of process 1: `vmm/guest/README.md`.

For the VM: the disk reports itself as an SSD, always, so that macOS reads less around each page.
`serial=0` in the boot arguments keeps kernel messages off the serial line, which saves seconds.
