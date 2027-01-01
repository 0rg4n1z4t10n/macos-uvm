# 5. Recovery as the base, and layers on top

From 23 December 20:04 UTC on.

## The rule

The owner, 23 December 21:09 and 22:09: recovery "may be everything we need" as the base, "the base image must only have essential and irreplaceable services. Then we can add things on top of that", and "shaving every millisecond possible".

Apple's recovery system is a small macOS that every Mac has on its disk: 1.1 GB, 3 GB as a raw disk, one large library cache with about a fifth of macOS's libraries. A trimmed full macOS was the way back, and was never needed.

**Nothing of Apple's leaves the Mac.** The base is made on each Mac from its own recovery volume, or from what Apple serves.

## A process 1 of our own

**What we saw:** with `launchd` cut down to our one job the first command still took 12.4 to 13.8 s in one session, with its restore mode 10.8 to 13.2, with our own process 1 8.8 and 9.6.

**What it does:** mounts the disks, makes a data volume in memory, starts our agent, the network and a small name service.

**What was missing without `launchd`:** any program that asks for one of Apple's services. Shell, curl, Perl, tar and SSH work. `hdiutil`, `defaults` and programs signed by a developer didn't.

**The answer: `launchd` on demand.** On a signal, our process 1 becomes Apple's `launchd` inside the running VM. Things that went wrong with it:

- **Commands ended with status 129 after the switch**, 3 of 12 starts. Our agent hands its listening socket to the next agent in a message. The kernel cleans up sockets that only a message refers to, and shuts them while doing so. Now the old agent keeps its socket until the new one says that it has it. With a program that provokes the clean-up on purpose the fault came each time before and never after. Failures: 2 of 8 before, 0 of 8 after (live 204, 205); later 26 of 26 clean.
- **`launchd` ignored its list of jobs** once files under `/System` had changed, and read the job files instead. Both are changed now.
- **Too many of Apple's jobs.** From 0.0.8 on the base starts none of them. Layers name what they need.

## The control channel

The first shell ran over the serial line: one command at a time, 7 KB/s. Compared on 24 December (`118.log`):

| Way | One command | Data |
|---|---|---|
| vsock with our agent | 10 to 13 ms | 33 to 38 MB/s |
| SSH | 46 to 172 ms, needs keys and network | not compared |
| virtio console | 17 ms | 0.25 to 0.4 MB/s |
| Serial shell | 300 to 520 ms | about 7 KB/s |

vsock won. It has no connection to the outside, so nothing has to be locked.

## The library loader looks for a thousand files

A kernel trace showed 1,066 file lookups at the start of every program. macOS's loader checks for each library whether somebody has put another version on the disk. It does so when the system volume isn't sealed, and when it takes the machine for one of Apple's own, which our boot flags said. Other flags brought it to 27. For process 1 the lookups always happen, so ours has no libraries at all.

## Layers

A layer is a disk image of its own, read-only in the VM, with a small file that says where it goes and which services it brings.

| What we saw | Cause | Fix |
|---|---|---|
| A second disk took 15.2 s to appear | Interrupt routes existed only for the first eight slots | 559a070f; nine disks at once then worked (`088.log`) |
| A layer was missing in 3 of 4 starts | The VM before had been stopped hard and left it marked as in use; macOS refuses to mount such a disk for writing | Check it first, else mount it read-only |
| "No mountable file systems" for a small layer | The guest had not finished giving back free space when the build step ended | Read it through a copy whose journal is replayed |
| `node` signed by its developer hung for minutes | The kernel asks `amfid`, that asks `trustd`, and that needs `dirhelper` for its folder | All three: 3.7 s the first time, then 0.06 s (live 199) |

**A library layer** with all of macOS's libraries, 4.6 GB, works on Intel: programs from WebKit to SwiftUI load. `launchd` takes 8.7 s with it instead of 1.5 to 1.8, and up to 27.8 s on a slow Mac; why is open. It is made from the Mac's own files and must never be pushed.

## What didn't fit

- **Saved states**, that is starting from a frozen running VM: turned down by the owner on the first day. Every start is a real start.
- **A bigger page size for signatures**: Intel's kernel accepts only 4 KB.
- **An agent without the C library**: 0.3 to 0.4 s at most, for much more code.

Sources: [vmm/recovery/README.md](../../../vmm/recovery/README.md), [vmm/guest/DECISIONS.md](../../../vmm/guest/DECISIONS.md), `docs/library-layer.md` on `claude/guest-init-zojnqy`, the control channel stream's notes.
