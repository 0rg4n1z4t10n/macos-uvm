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

Tried and left out:

- Unpacking only the parts of the library cache that a start reads: 4.3 s, against 4.0 packed and 2.8 all unpacked.
- Reading those parts ahead from the first process, one after the other: moved the time, saved none.
- Network naming through Apple's `configd` with its code replaced: works, but slower than our own program.
- Hashes for the code part of the library cache only (`CACHE_HASHES=code`, off): no gain shown in 4 rounds, and a damaged image could give
  wrong data without anyone noticing.
- `trace`, `ktrace.c` and `resident.c` are test tools and not in the image's start.

Being measured: services as copies of `uvm-init` in place of new programs (`uvm.fork=0` turns it off), three helpers that read
what comes next on idle processors (`uvm.warm=0`).
