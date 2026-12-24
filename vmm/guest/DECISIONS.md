# Process 1, its services and the control channel: what we chose and why

For the project's record of boot decisions. Times are from GitHub's Intel Macs, where our VM runs inside another one, so they are
longer than on a Mac of your own. "Live N" is `vmm/live/N.sh`; its log is on the `vmm-logs` branch of the session that ran it.

| Choice | Why | Instead of | What it saved | Risk | How to turn it off |
|---|---|---|---|---|---|
| Our own first process, no launchd | The base should have only services it can't do without | Apple's launchd with fewer jobs: 12.4 to 13.8 s to ready; its restore mode: 10.8 to 13.2 s | ready at 8.8 and 9.6 s | Programs that ask launchd for a service fail (list in README.md) | `PID1=` empty in `mkrecovery.sh`; `kill -USR1 1` in a running VM |
| The first process has no libraries (`pid1.c`) | `dyld` of process 1 looks for about 1000 library files on the disk, whatever the boot flags say | `uvm-init` itself as process 1 | 1.4 s to ready, 1.0 s to a web answer (four starts each, in turns, a slow Mac, APFS) | One first start of a new image never got ready, no cause found; the rest did | `PID1=uvm-init` |
| Boot flags 0x49 in place of 0x79 (`kcboot.c`) | With the two others macOS takes itself for one of Apple's own machines, and each program looks for library files on the disk | the flags of a Mac with system protection off | 27 lookups at the start of a program in place of 1066 | none seen | `UVM_VMM_BOOT_FLAGS=0x79` |
| launchd on demand | Some programs need it, most starts don't | launchd from the start | the row above | The signal has to come before the program that needs it | it only happens on that signal |
| Our agent hands its listening socket to the next one | macOS keeps a vsock port taken while a connection is open, so a new agent couldn't listen | ending all commands at the change | nothing at the start; no command is lost | | |
| vsock for commands | A command takes 10 ms, and it is the fastest for data | SSH: 46 to 172 ms a command, needs keys and the network. Virtio console: 17 ms, under 0.4 MB/s. Serial: one command at a time, about 7 KB/s | | Needs our agent in the guest | |
| Name lookups and address by our own programs (`dns`, `net`) | `configd` and `mDNSResponder` need launchd | Apple's two services | the network is ready 0.2 s after process 1, in place of up to 9 s | Only what `/etc/resolv.conf` can say, no Bonjour | `uvm.net=0` |
| One more accepted entitlement in the network driver (`netkey.py`) | Only programs with Apple's own entitlement may name the network card | switching the signature checks off | the row above | Changes a few bytes of the loaded driver; stops with a message on a kernel it doesn't know | `NETKEY=` empty |
| The library cache isn't compressed on the disk | Unpacking it costs processor time at every start | Apple's packing | about 1.3 s | 0.74 GB as a packed image, against 0.78 with Apple's packing, but larger on the disk | `UNCOMPRESS=` empty |
| Its signature has hashes of 20 bytes (`resign.py`) | The kernel reads and copies all of it before the first program with libraries runs | Apple's 32 bytes, 7 MB; larger pages are refused on Intel | about 0.25 s | The cache no longer has Apple's signature; pages are still checked | `RESIGN=0` |
| `amfi_allow_any_signature` stays off | A job should see the same signature checks as on a normal Mac | on, so that developers' programs run without `amfid` | | | add it to the boot arguments |
| The Data volume is in memory | Every start is a fresh one | a disk of its own | not measured by itself | Files there use the VM's memory | no switch; `uvm.data=MB` sets its limit |
| Services are copies of `uvm-init`, not new programs (`branch()` in `init.c`) | Each new program costs dyld's start and its pages | `exec` for each service | 0.1 to 0.15 s until the agent listens, together with the next row (live 169) | They share one program file, so `ps` shows names we write ourselves; `net` stays a program of its own for its entitlement | `uvm.fork=0` |
| Process 1 asks the disk for all it knows will be needed (`F_RDADVISE`), then three helpers read it on idle processors (`/usr/local/uvm/warm`) | A page that a program meets first is a wait of about 2 ms for the disk, one after the other | reading in order as it's needed | 0.37 s from process 1 to the first command with the row above: 1.09 s against 1.46, faster in 4 of 4 rounds (live 169) | The list belongs to one macOS build; with another it helps less or not at all, nothing fails | `uvm.warm=0`; `WARM=` empty leaves the list out |
| `/etc/ssh` is a folder of links | Copying Apple's files to the Data volume at each start read them all | copying `/etc` | not measured by itself | A program that changes a file there has to replace the link | `uvm.etc=copy` |
| Name lookups don't load libnetwork (`quiet_lookup()` in `hostbase/hostfs.c`, one byte of the library cache) | `getaddrinfo` loads it and 212 libraries with it, 20 MB, to wake a VPN and for networks without IPv4, before it asks anything: 1.3 of the 1.35 s of a first lookup (live 168) | reading those libraries ahead: 0.19 s a lookup, but 0.4 s more to the first command (live 169) | 30 ms a first lookup against 1.57 s, web answer 5.1 s after the VM's start against 7.3 (live 169, medians of six starts each) | A VPN that starts by name, or an IPv6-only network with an address typed as IPv4, won't work; the byte is found by the code around it and left alone where that differs. Such an image isn't for a registry: `image.json` (`disk.changed`) and `/usr/local/uvm/changed` name the change | `LIBNETWORK=1` when the image or map is made |
| A layer says in `uvm-layer.json` what it adds (`layers.c`) | An image has to bring tools and services without a change of the base | fixed folder names in a layer: nothing to read, but no order and no choice | costs nothing without layers: the file is read after a mount | Commands wait for the mounts only with `uvm.layers=N` | leave the file out |
| The library cache's signature has hashes for the code only (`code_pages()` in `hostbase/hostfs.c`, `recovery/resign.py`), 2.9 MB in place of 4.3 | The kernel reads the signature before the first program runs. Each page of it is used for the first time twice, in the file's memory and in the kernel's copy, and that is slow under a virtual machine | hashes for 16 KB pages: an Intel kernel takes only 4 KB. The signature in two parts: about the same, but with a boot argument and more code | 0.83 s from process 1 to the first command against 1.20, faster in 4 of 4 rounds (live 182) | Damage to the data part of the file isn't noticed when a page is read; what a registry delivers is checked as a whole | `CACHE_HASHES=all` when the image is made |
| The list of what to read ahead has only pages that a start used (`resident -u`, `ci/warmlist.sh`): 7.2 MB in place of 16.5 | The old list had all that was in memory after a start, also what the kernel had only read around the used pages. Reading those costs memory that nobody needs | no list: slower (live 176) | 1.06 s against 1.20 alone, and 0.67 s together with the row above, faster in 5 of 5 rounds; from VM start 3.33 s against 5.31 (medians, live 182) | as for the list itself | `WARM=` with another list |
| The network's program starts in a thread beside the folders' setup (`start_net()` in `init.c`) | They took 46 ms before the folders were begun | one after the other | about 0.03 s of `uvm-init`'s own part (live 176) | the name service's socket is there before the first command, as before. Services that are copies of `uvm-init` must not start in a thread: while the disks did, a layer was once not mounted (live 182, one of four starts) | `uvm.beside=0` |
| While memory is still being set up, `uvm-init` raises the limit for wired memory by what is missing (`raise_limit()` in `init.c`) | With `UVM_VMM_PAGES_LATER` the kernel counts that memory as wired, so `mlock` fails for every program | leaving the setup in the start: about 0.3 s on a slow Mac, more on others (kernel thread) | makes that saving possible, nothing by itself | For the first seconds a program could wire more than Apple allows. It ends at Apple's value | nothing happens when no memory is missing |

Tried and left out:

- Unpacking only the parts of the library cache that a start reads: 4.3 s, against 4.0 packed and 2.8 all unpacked.
- Reading those parts ahead from the first process, one after the other: moved the time, saved none.
- Network naming through Apple's `configd` with its code replaced: works, but slower than our own program.
- `trace`, `ktrace.c` and `resident.c` are test tools and not in the image's start.
- The first lookup by our own service in the background (`uvm.look=1`, off): halves the next one, 0.63 s against 1.27, at the cost of
  the same work for starts that never look up a name.
- Two waits seen in a kernel trace (live 168) of a start with helpers but without the disk's reads asked for first: dyld's
  private mapping of the library cache waits until no read of the file is running (168 ms), and the kernel reads and copies
  the cache's signature (186 ms). Mapping without waiting (`UVM_VMM_SET=vm_object_copy_delayed_paging_wait_disable=1`) saved 6 ms with today's settings, and
  handing the signature to the kernel from a helper (`uvm.warm=32`) cost 0.1 s (live 170, five starts each).
- Network, disks and name service 150 ms after the agent (`uvm.later=150`): 1.10 s to the first command against 1.09 (live 170).

Being measured (live 183):

- The disk's reads asked for by another process beside `uvm-init`'s start (`uvm.warm=64`).
- The first command by `/bin/bash` itself: Apple's `/bin/sh` is a program that only starts it.
- The library cache's signature in two parts (`CACHE_HASHES=later`, off; README.md), the large one handed over beside the start or after
  the first command. With hashes for the whole file: 0.91 s beside the start and 0.83 after the first command, against 1.01 (live 176, six rounds).
  The boot argument it needs, `cs_enforcement_disable=1`, turns off what the kernel calls system enforcement: that one signature
  covers each part of the library cache that is mapped, for all programs or for one that maps parts of it itself (`vm_unix.c`).
  Enforcement for programs is off by default on a Mac. A program can have it for itself (`CS_ENFORCEMENT`), and would be killed at a page
  without a hash. On an Intel Mac of 420 processes only Apple's `UserEventAgent` had it (live 181); Developer ID programs with the hardened runtime,
  such as GitHub's Node, don't, and hardened test programs loaded 26 libraries without the full signature (live 180). So only the
  switch to launchd has to wait for it.
