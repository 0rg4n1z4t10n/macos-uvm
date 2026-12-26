# Corrections from the KVM stream (its own part of the chapters)

2026-12-26. For chapters 6 and 13, `open-questions.md` and `timeline.md`.

| Where | It says | It should say |
|---|---|---|
| Chapter 6, "Found on the way" | A VM that is killed while it writes to a writable system disk comes back damaged. The `-v` release has to refuse to restart such a VM | True for the version up to d772b083: `fsck_hfs` found damage after a kill, though every synced file was there. Since 2875eec6 that disk gets an HFS+ journal at its first write, and macOS's check found nothing wrong at any of the 4 starts that came up after a kill, nor after a shutdown (`056.log` on 51740907341-ports). That version isn't in a release yet, so the refusal stays until it is |
| Chapter 6, "its data disk stays clean" | no figure | 8 of 8 kills, 3 of them with a `sync` every 0.2 s (`055.log`, `057.log`). What wasn't synced is lost, some seconds' worth |
| Chapter 6, folders | "Small files are slow, 7 to 22 ms each" | For each new file. A file that `cp` copies takes over 100 ms on GitHub's Macs: macOS asks about 65 questions for it, at some 1.8 ms each |
| Chapter 6, ports | "about 70 MB/s (report)" | 69 to 75 MB/s, 4 transfers of 50 MB at once; a round trip 2.9 to 4.3 ms, a new connection 6 to 9 ms (`022.log`, `024.log`) |
| Chapter 13, "about 35 faults in its devices fixed" | one figure | That was by the morning of 24 December. The load tests of 25 December found four more: nine disks and 1,200 connections at once, stops in the middle of writes, 200 starts |
| `open-questions.md`, "Shared folders … not released" | | Still so on 26 December at 05:00 |

## How shared folders and ports came about, 25 December

- **04:09** the gaps beside `docker run` were counted: ten, ports and live folders first.
- **Ports** needed no network card: the agent in the guest opens the connection, the control channel carries it.
- **Folders:** recovery's kernel has Apple's virtio-fs driver, so no NFS or SMB was needed. Its hard part was what macOS remembers. The
  driver never asks twice for a name or for a file's contents, so a change on the Mac stayed unseen. Three things together cured it: the VMM listens
  to the Mac's file events, it answers one question about a changed file with "gone" when our agent asks, and it gives the file a new number.
  13 kinds of change then showed up in the VM's very next command.
- **`-v .:/src` failed at first**, because macOS's top folder is read-only. The base got 6 GB of room that takes no space, and the disk
  becomes writable only when a folder needs it. The base itself is never written: changes go to a file of the VM's own.
- **The first `-v` took 1.5 to 5 s.** Two causes: `mount_virtiofs` loads for 1 to 2 s, so our own program does the mount; and macOS filled
  a table of 5 to 500 MB with zeros when the disk became writable, because our base came without that table. An empty one of 128 KB cured it. After that 0.04 to 0.06 s.

Tried without gain for small files: answering on the processor's own thread, a thread that waits awake (`039.log`).
