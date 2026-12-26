# uvm-vmm (Intel): our VMM on Hypervisor.framework

Starting point: [hyperkit](https://github.com/moby/hyperkit) at commit
3cb0d5475244761c61e6fd4a562702c26b46f846 (itself xhyve, a port of FreeBSD's bhyve
to Hypervisor.framework). BSD licensed; see `LICENSE.hyperkit` and each file's
header. Removed: the OCaml qcow backend, vpnkit networking and virtio-9p (`virtio-fs` is our own).

Goal: boot x86_64 macOS (≤ macOS 26) through UEFI + OpenCore as fast as the guest
allows, with the uvm backend interface on top (`uvm-vmm run --bundle --control`).
What macOS needs beyond what hyperkit has is tracked in `../README.md`.

## Publishing ports (`-p`)

    uvm-vmm-core ... -s 7,virtio-sock,guest_cid=3,path=DIR -p 8080:80 -p 0.0.0.0:2222:22/tcp -p [::1]:0:80 ...

`-p [IP:]HOSTPORT:GUESTPORT[/tcp]` publishes a TCP port of the guest on the host, like `docker run -p`. It needs neither a
network card nor root: `src/lib/publish.c` listens on the host and passes each connection through the virtio-sock device to
our agent, which connects to 127.0.0.1 in the guest, or to ::1 if that is refused (`connect` in
[`docs/spec/agent-protocol.md`](../../docs/spec/agent-protocol.md)).

- Without an address it is 127.0.0.1, so only this machine reaches it. Docker's default is every interface: `0.0.0.0:8080:80`.
  An IPv6 address needs brackets, and `[::]` doesn't include IPv4. Names, port ranges and UDP aren't supported.
- HOSTPORT 0 takes any free port. Each one is reported on stderr before the VM is made: `uvm-vmm: port 127.0.0.1:49152 -> 80`.
- A port that can't be had ends the VMM before that, with `uvm-vmm: cannot publish port 127.0.0.1:8080: it is taken` (or the
  system's reason) and exit code 69. A wrong option, or no virtio-sock device, gives 64.
- Under 1024, macOS lets programs that aren't root listen on `0.0.0.0` and `[::]` only.
- Clients may come while the guest still starts. They wait for the agent, up to two minutes. After that a port where nothing
  listens resets the connection, as docker's does. Each direction ends by itself.
- 800 connections at a time; more wait until one ends. Servers in the guest see 127.0.0.1 as the client's address.

A VM without `-p` has nothing of this, no thread either. `tests/test_publish.c` tests it against a made-up guest,
`../kvm/linuxguest.sh` with a real one.

## Writes to a disk in a file of their own (`writes=FILE`)

    uvm-vmm-core ... -s 3,virtio-blk,base/disk.img,writes=disk.writes ...

The VM can write to the disk, but its file is only read, so any number of VMs can have the same one without copies. FILE takes the
pages that this VM has written (`src/lib/block_cow.c`), and is there again for its next start. It counts as large as the disk and
takes the space of what was written. If the disk's file has changed since, FILE is emptied. It works for a map of the host's files
too, which can't be written to otherwise. `uvm-start` and `direct-boot.sh` give the system disk one, `disk.writes` in the VM's folder.

## Sharing a folder (`virtio-fs`)

    uvm-vmm-core ... -s 9,virtio-fs,tag=src,path=/Users/me/src -s 10,virtio-fs,ro,tag=tools,path=/opt/tools ...

Each device gives the guest one folder of the host, as it is at every moment, both ways. A Linux guest mounts it with
`mount -t virtiofs src /mnt`, a macOS guest with `/usr/local/uvm/uvm-init share src /mnt` (`../guest/README.md`) or Apple's `mount_virtiofs src /mnt`, which is
slow to start (recovery has both the command and the driver).

| Option | |
|---|---|
| `tag=TAG` | what the guest mounts it by, 1 to 36 bytes |
| `path=FOLDER` | last, so it may hold commas; may itself be a link |
| `ro` | every change fails with `EROFS`, decided on the host |
| `uid=N`, `gid=N` | who owns the files in the guest; 0 and 0 without them |
| `cache=MS` | how long the guest may go without asking again whether a file changed; 100 without it |
| `hold=MS` | the same for the size and times of a file in a macOS guest, in whole seconds; 0 without it, until a Mac has run it |

- **Nothing outside the folder can be reached.** The guest is not trusted: paths are opened below the folder without following
  a symbolic link in any part, so a link out of the folder leads to the guest's own files. Devices can't be made there.
- Everything happens as the user who runs the VMM. That user's files belong to `uid` in the guest, others keep their number.
  `chown` succeeds without effect. Setuid bits are neither shown nor set. If root runs the VMM, new files are given to whom the
  folder belongs.
- What the host changes, a Linux guest sees within 100 ms (`cache=`). macOS as the guest would never see it, because Apple's
  driver asks only once for a name and for contents. So `src/lib/share_watch.c` listens to the host's file events, and has the
  agent in the guest refresh what the guest knows (the operation `refresh` of `../../docs/spec/agent-protocol.md`). A command
  that starts through the agent sees everything the host changed before it; it waits for that, some hundredths of a second as a
  rule, and 10 s at most: on GitHub's slow Macs 4 ms go into each changed file that the guest knew, 12 s into 3,000. Without our
  agent in the guest, only new files show.
- macOS asks for a file's size and times some 35 times while it copies it. With `hold=1000` it may keep them for a second, except for a
  file with several names or one that it has come to by a second way. If the host changes a file that the guest asked about within
  that second, the next command waits until it is over, and a program that already runs sees the change up to a second later.
- A program in a macOS guest that opens a file at the very moment the host replaces it gets the old one. If the host keeps
  replacing it, an open may fail with `ESTALE` once in a while (2 of 973 with 20 replacements a second), and a read with `EIO` if
  the host has just made the file shorter. It never gets the wrong contents.
- Programs in the guest that watch files (fsevents, inotify) don't learn of the host's changes.
- Apple's driver treats two names of one file (hard links) as two files, and so a file that a program holds open since it made
  it and the same file opened by its name: each keeps the contents it has read. Nothing the device answers changes that.
- Locks (`flock`, `fcntl`) work among the guest's programs, not between guest and host.
- `fsync` in a Linux guest is `fsync` on the host. macOS as the guest does it whenever a file is closed, 10 ms each, so there it does
  nothing: what the guest has written survives the guest and the VMM, not a power cut of the host just after it.
- A macOS guest doesn't change a file's access time by reading it or by `touch -a`.
- macOS asks the user before it lets the VMM into Desktop, Documents, Downloads or a removable disk.

`src/lib/fuse_server.c` serves the FUSE protocol and knows nothing of VMs; `src/lib/pci_virtio_fs.c` is the device.
`UVM_VMM_FS_TRACE=1` prints every request. `tests/test_fs.c` and the fuzzers `fuse` and `virtio_fs` test both without a VM,
`../kvm/linuxguest.sh` with a Linux guest.

## Profiling a guest

`UVM_VMM_PROF=FILE` samples every running vCPU each `UVM_VMM_PROF_US` microseconds
(default 1000): guest RIP, stack and the exit that followed, plus what the VMM
spent on each kind of exit, port and device address every 100 ms. The guest is
unchanged and off means one test per VM entry and exit. FILE is written as the VM
runs, so a killed VM loses at most the last 100 ms. `../tools/kprof.py` reads it
and finds function names in a Kernel Debug Kit; its header describes the format.
`src/lib/uvm_prof.c` explains how ticks are attributed.
