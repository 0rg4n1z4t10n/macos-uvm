# vmm/guest/: the first process and base services of the macOS guest

One small C program, `uvm-init`, and on Intel a tiny static one, `uvm-pid1`, installed as
`/sbin/launchd` of the recovery-based image (`PID1=uvm` for `vmm/recovery/mkrecovery.sh`; Apple's
launchd stays as `/sbin/launchd.apple`). `uvm-init` uses libSystem only, so it needs none of Apple's
services. `uvm-pid1` uses nothing, see "Libraries at the start of a program".

| Part | What it does | Why the base can't do without it |
|---|---|---|
| process 1 (`pid1.c`, and its child `init.c`; on Apple silicon `init.c` alone) | RAM volumes for Data and /Volumes, starts and restarts the services below, reaps orphans, halts | the kernel panics without a process 1; the system volume is read-only |
| `agent` | runs commands for the host over vsock: separate stdin, stdout and stderr, terminals with resize, signals, exit codes, files in and out; passes connections on to TCP ports of the guest (`connect`, for `uvm-vmm-core -p`) | the only way in |
| `net` | has the kernel name the network card (configd's job otherwise), DHCP, default route, resolv.conf | macOS doesn't create en0 by itself |
| `dns` | answers name lookups on mDNSResponder's socket, from /etc/hosts and the DHCP server's DNS | libSystem's getaddrinfo asks only that socket |
| `disks` | mounts extra disks (layers) under /Volumes by name, then ends | diskarbitrationd does it 105 s after the shell |

No service of Apple's is in the base. Everything else (launchd, configd, mDNSResponder,
diskarbitrationd, trustd, amfid, ...) is for layers that need it, see below.

## A folder anywhere, and a writable system disk

`/usr/local/uvm/uvm-init writable FOLDER...` makes each folder if it isn't there, so that files can be made in it: `/src` to mount a
shared folder on, or `/usr/local` for Homebrew. The system disk starts read-only. The first folder that needs it has it mounted
writable, and it stays so until the VM ends. A start that doesn't need this pays nothing. `hostfs` leaves 6 GB free on the disk
(`free` in `base-spec.sh`), and the VM's changes are in a file of its own (`writes=` in `../hv/README.md`). On a disk that can't be
written to, like a layer that is shared, a volume in memory goes over the nearest folder; what was there still shows, but folders
below stay read-only.

`/usr/local/uvm/uvm-init share TAG FOLDER [TAG FOLDER]...` does that for each folder and puts the shared folder TAG there. It calls
mount(2) with the UUID that the driver has for the tag, which takes some hundredths of a second. `/sbin/mount_virtiofs` does the
same after it has loaded Foundation, 1 to 2.4 s the first time on GitHub's Macs. It is used only where our own call fails.

## Without launchd, and launchd on demand

Tried in one VM with none of Apple's services, then again after the hand-over (live scripts 135, 140):

| Works without | Needs launchd's jobs |
|---|---|
| sh, perl, tar, curl over https, name lookups; GitHub's `node` and its runner program, Apple's `git` (live 208, 209) | programs signed by a developer (GitHub's own `node`), but only with `UVM_VMM_SECURE=1`: `amfid` checks them |
| ad hoc signed programs, such as `node` after `codesign -f -s -`, which works too | `codesign -v`, `security`, GitHub's runner when it calls GitHub |
| `launchctl`, `scutil`: start, but have nothing to ask | |
| `defaults`: the agent has programs read and write settings files themselves (`__CFPREFERENCES_AVOID_DAEMON=1`) as long as no `cfprefsd` is there. `mktemp`, root's own temporary folder: made at the start, `dirhelper` makes other users' | `hdiutil`, `diskutil`: `diskarbitrationd` and others |
| | `dscl`: `opendirectoryd` |

`kill -USR1 1` makes process 1 Apple's launchd (`/sbin/launchd.apple`), with the jobs that the image
has. Open connections and running commands go on. Our agent goes on too, until launchd has
started its job for a new one, which gets the listening socket from it (`agent --take-over SOCKET`), so no
connection is refused. A new one is needed because only programs it starts find launchd's services. `net` and `dns` go on when the
image has jobs for them (`JOB="agent net dns"`; each job waits for the old process to end,
`uvm-init follow`); otherwise they stop, for configd and mDNSResponder.

With the code signing driver on (`UVM_VMM_SECURE=1`), a developer's program, such as GitHub's own `node`, needs launchd with three jobs: `amfid` (its plist is
`com.apple.MobileFileIntegrity`), `trustd` and `dirhelper` (`KEEP='MobileFileIntegrity|trustd|dirhelper'` for `recovery/jobs.sh`). Without `dirhelper`,
`trustd` finds no folder for its files, ends itself after 0.1 s and is started again every 10 s, and the program waits (live 198). With the three, the first
start of `node --version` took 3.7 s on a GitHub Mac and later ones 0.06 s; the three and trustd's helper use 30 MB (live 199).

Boot arguments: `uvm.net=0` (`lo0` still works), `uvm.disks=0`, `uvm.shell=1` (serial shell), `uvm.hostname=NAME`,
`uvm.data=MB` (limit of the RAM Data volume), `uvm.etc=copy`, `uvm.layers=N`, `uvm.launchd=1` (launchd takes
over as soon as our services run; on Apple silicon process 1 takes no signals). Marks in
nanoseconds of kernel uptime are in `/var/run/uvm-init.txt`, mounted layers in
`/var/run/uvm-disks.txt`.

## Checks that are off for speed

| Off | What it no longer protects | Who needs it on | On again |
|---|---|---|---|
| macOS's code signing driver (`amfi_get_out_of_my_way=1`, added to the guest's boot arguments by the VMM, `kcboot.c`) | A program runs whoever signed it, also with entitlements it has no right to | tests of signing, entitlements, provisioning or library validation; anything that has to fail as it would on a normal Mac | `UVM_VMM_AMFI=1` |
| The kernel's check that one signature covers the whole library cache, until the agent first calls | A changed page of our own image's library file, during the start only: it's back before the first command | nobody we know of | `UVM_VMM_CACHE_LATER=0`, with an image made with `CACHE_HASHES=code` |
| The end of a program with `CS_KILL` or `CS_HARD` when it uses code of the library cache that has no hash (yet) | Code of the cache that our signature has no hash for, which there is only until the second part arrives. A page that differs from its hash still ends the program | nobody we know of | `UVM_VMM_KILL_UNSIGNED=1`; commands then wait for the second part |

`UVM_VMM_SECURE=1` in the VMM's environment brings back all that a job can notice, for the VM as a whole. The check of each
page against its signature stays on by default (`cs_enforcement_disable=1` saved nothing): a changed program that was signed
with `codesign -o kill` is killed either way (live 209).

## Apple's services as layers

The base has none of Apple's services. `vmm/recovery/service-layer.py ROOT OUT RECIPE...` makes a layer with those that a group of programs needs, from
a mounted system; the recipes are in `vmm/recovery/services`, each with its jobs, the reason and commands that try it (`--try RECIPE`). They are
there once launchd runs (`kill -USR1 1`). A layer holds copies of Apple's job files, so it's made where it's used and not published.

| Recipe | For | Jobs | There after |
|---|---|---|---|
| `code-signing` | `codesign -v` of a developer's or Apple's program; with `UVM_VMM_SECURE=1` also to run a developer's program | `amfid`, `trustd`, `dirhelper` | |
| `keychain` | `security`, `codesign -s` with a certificate from a keychain | the three and `securityd` | |
| `runner` | GitHub's runner program: .NET reads GitHub's certificate with `securityd`; without it "The SSL connection could not be established" | `securityd`, `trustd`, `dirhelper` | 1.5 to 1.8 s |
| `network` | programs that ask macOS about the network (`scutil`, reachability, `URLSession`) | `configd`, `mDNSResponder`, its helper, `notifyd`, and ours that tells `configd` what our `net` set up | 3.1 to 3.5 s |
| `disk-images` | `hdiutil`, `diskutil` | `network`'s and `diskarbitrationd`, `storagekitd`, `hdiejectd`, `diskimagesiod` | 3.3 to 6.7 s |
| `accounts` | commands as another user, `id` and `su` by name | none: `uvm-adduser NAME [UID]` puts the user into `/etc/master.passwd` | at once |

The times are from the ask until all jobs are there, seen from the host on GitHub's Macs (live 220, 221). Without any layer these work: sh, perl, tar, curl, git,
node, name lookups, ad hoc signing (`codesign -f -s -`) and `codesign -v` of the result.

- Without launchd `codesign -v` says "invalid signature" about a developer's program and "not trusted" about Apple's: it got no answer about the
  certificate (live 210). With the jobs, it accepts them and refuses a changed copy (live 216, 218).
- `codesign -v` turns the file cache off and reads a program 4 KB at a time. On a GitHub Mac, where our VM runs inside another one, each read took about
  1 ms, so node's 120 MB took 30 s. Pages that are in memory are used: after `cat node > /dev/null` it took 0.5 s (live 214, 215).
- `configd` removes the default route and `/etc/resolv.conf` that our `net` made, and names are no longer found (live 211, 219). `network.sh` gives it the
  address, router and name servers from `/var/run/uvm-lease.txt`, again whenever they change; `mDNSResponder` then takes our `dns`'s place.
- `diskarbitrationd` ends itself without `configd` (live 219).
- Recovery's `opendirectoryd` only has the local database and not the part that answers `getpwnam`, so it's of no use for `id` or `su` (live 220). macOS reads
  `/etc/master.passwd` when nobody answers.
- `spctl` doesn't work ("internal error in Code Signing subsystem"), as recovery has no `syspolicyd`. Notarisation wasn't tried.

## Layers

A layer is an extra disk (HFS+ or APFS). The `disks` service mounts it as `/Volumes/NAME`, NAME being its volume name. A file
`uvm-layer.json` at its top says what it adds to the system; without one it adds nothing:

```json
{"order": 100, "path": ["bin", "tools/bin"], "services": ["jobs/com.example.db.plist"]}
```

- `path`: folders of the layer, put before the default PATH of the agent's commands. A command that brings its own PATH
  keeps it.
- `mount`: a folder of the system that the layer's volume is mounted on, read-only, in place of `/Volumes/NAME`.
- `libraries`: true if the layer brings another library cache of Apple's, by its `mount` (`/System/Library/dyld`). Its files have to be root's, or the
  kernel refuses them and programs keep the base's. Programs use it from the moment that
  launchd takes over, since what runs before keeps the first one.
- `services`: launchd job files of the layer, loaded when launchd runs (`kill -USR1 1`), also when it already does. Programs in them
  are named by their full path, `/Volumes/NAME/...`. launchd wants its files to be root's, so it gets a copy.
- `order`: 0 to 999, 100 if absent. Lower comes first in PATH and is loaded first; then the order of mounting decides.

Paths are inside the layer: no `/` at the start, no `..`, no `:`. A wrong file is reported in the log and ignored, and the
layer is still mounted. Unknown names are ignored.

Commands and mounts begin at about the same time. With the boot argument `uvm.layers=N` a command waits until N
extra disks are mounted, but not for longer than the agent's first 20 s; whoever starts the VM knows N. `layers.c` has the code; its notes are in
`/var/run/uvm-layers`, one file for each layer.

A disk that can't be read or mounted at once is tried again for about 2 s. An HFS+ volume whose VM was stopped hard is checked first, and
mounted read-only where that fails. `/var/run/uvm-disks.log` says what happened. Better give each VM a clone of a layer's disk.

## Libraries at the start of a program

dyld can use a library file on disk in place of the one in its cache. To know whether it has to, it looks for
a file behind each of the 1000 cached libraries. Two places did that, seen in the kernel's trace (live
scripts 148, 159):

- **Every program**, about 1070 lookups each, because our VMM told the kernel that a "special booter" had
  started it, which makes the guest count as Apple-internal. With the boot flags corrected (`kcboot.c`)
  a program makes about 27.
- **Process 1**, always: its dyld looks once per boot and tells the others in `kern.dyld_flags`, which only
  process 1 may set. `uvm-pid1` has no dyld, so it sets the flags without a search.

A library put on disk in place of a cached one is therefore ignored, as on a normal Mac.

`build/ktrace` prints what the kernel recorded since boot, with paths, for a boot with
`trace=300000 trace_typefilter=C3,C4,C1f,S0130`; Apple's `fs_usage` and `dtrace` don't run here.

The first program with libraries also has the kernel read the library cache's signature and map the cache. After
that a new program such as `true` takes about 25 ms.

Reading it means a first use of memory twice for each page of it, for the file and for the kernel's copy, so it has hashes for the code
only, 2.9 MB (`CACHE_HASHES=all` gives the whole file hashes, 4.3 MB). `hostbase.sh` also has
`hostfs` show dyld a signature of one page and keep the full one behind it (`CACHE_HASHES=later`), which `uvm-pid1`
hands to the kernel after the first command, or 2 s after the start. The kernel wants one signature to cover the whole cache when the first program
maps it, so the VMM turns that check off in the loaded kernel and on again when the agent first calls, before any command
(`kcboot.c`), with `UVM_VMM_CACHE_LATER=1`. `CACHE_HASHES=code`, the default again since 25 Dec, makes an image with one signature, and without `UVM_VMM_CACHE_LATER=1` the kernel's check is left alone.
Until the full one is there, code pages have no hash. The kernel judges a fault in the cache by the shared region's own map, which always enforces
signatures, so for every program such a page is a violation, with Apple's code signing driver on or off. A program with `CS_KILL` is killed, one with
`CS_HARD` doesn't get the page and crashes, and any other only loses its mark as valid. That hit all 23 such programs
of 33 that a test started as the first command (live 234). So the VMM turns enforcement off for that one map (`pages_before_their_hash()` in `kcboot.c`) and says so with `uvm.hold=0`.
Without that argument, as with another VMM or a kernel it doesn't know, process 1 hands the full signature over beside the start and the agent holds commands
until `/var/run/uvm-signed` says that the kernel has it. `uvm-init` starts launchd only then in any case. `build/early` tries it as the first command, `build/signed`
shows how far the kernel has hashes for a file.

## Reading ahead

Between process 1 and the first command, most of the time goes into waiting for the disk and into the first use of each
page of memory. `uvm-pid1` therefore asks the disk for everything the start is known to read, and three helpers of it read
the same on idle processors. `/usr/local/uvm/warm` says what: files, with the ranges in KB, and with `?` the names that are
only looked up. The part after `!` is for the first name lookup, on systems where that loads libnetwork; it's read
after the first command has ended (`/var/run/uvm-first-command`), so that it never competes with it.

The list fits one build of macOS (`warm/BUILD.txt`). `ci/warmlist.sh BASE LIST` makes it with one start of the image, and
`ci/mkbase.sh` does so for a build without one. `uvm.warm=N` is a sum of 1 (helpers), 2 (the disk is asked first), 4 (helpers look
up names), 8 (second part), 16 (only after the first command), 32 (helpers hand the cache's signature to the kernel),
128 (the full signature is never handed over, for tests), 256 (only after the first command) and 512 (two helpers in place of three); 287 is the default.

`uvm-init` starts the agent and the disks first, then the network's program in a thread while it sets up the folders
(`uvm.beside=0`: one after the other). It starts `agent`, `dns` and `disks` as copies of itself: a new program would cost dyld's start each time
(`uvm.fork=0` does that). `uvm.later=MS` starts all but the agent later; a name lookup in that time waits for `dns`.

## Name lookups

`getaddrinfo` loads libnetwork before it asks anything, for VPNs that start by name and for networks without IPv4: 212 more
libraries, 1.2 to 1.7 s for the first program that does it after a start. `hostbase/hostfs.c` changes one byte of the library
cache so that it doesn't, and a first lookup takes 25 to 39 ms (live 169, six starts each). `LIBNETWORK=1` keeps
Apple's way. `/usr/local/uvm/changed` and `image.json` say when an image has the change.

## Which channel

Measured in one VM each on GitHub Mac runners (macOS 15.7 recovery, 4 CPUs, 4 GB, `ci/chanbench.py`,
median; vsock and SSH side by side in live script 139, the other two in 118). The runners are VMs
themselves, which makes every number larger than on a Mac of one's own.

| | vsock | virtio console | serial shell | SSH, new connection | SSH, shared connection |
|---|---|---|---|---|---|
| one byte and back | 2.3 ms | 6.9 ms | | 3.6 ms | 4.5 ms |
| `/usr/bin/true` to its exit code | 10 ms | 17 ms | 300 to 520 ms | 172 ms | 46 ms |
| 16 of them at once | 0.31 s | | | 1.76 s | 0.37 s |
| to the guest | 52 MB/s | 0.36 MB/s | | 18 MB/s | 27 MB/s |
| from the guest | 61 MB/s | 0.25 MB/s | 0.007 MB/s | 42 MB/s | 36 MB/s |
| several commands at once | yes | yes, over our own framing | no | yes | yes |
| stdout and stderr apart | yes | yes | no | yes | yes |
| terminal with resize, exit codes | yes | yes | exit codes only | yes | yes |
| a signal to a running command | yes | yes | no | no | no |
| needs in the guest | our agent, Apple's driver | our agent, Apple's driver | a shell on the console, kernel messages in between | sshd, its user and keys, a working network | the same |

vsock is the choice: fastest, one connection per command with nothing to configure, and it works
before the network and with kernel messages off the serial line, which saves seconds at boot.
The virtio console stays as the fallback for a VMM without vsock.

## Naming the network card

Apple's network driver names a card only for a program with the entitlement
`com.apple.networking.ionetworkstack.user-client`, which macOS accepts only from Apple's own
programs while its code signing checks are on. An ad hoc signed program may carry entitlements
that start with `com.apple.security.` (others get it killed), so `uvm-net` has
`com.apple.security.uvm-names-network-interfaces` and the driver is made to accept that one. For a direct
boot `netkey.py COLLECTION KEY` changes the kernel collection: both checks ask for Apple's
entitlement and then for ours, so that configd still works after a hand-over to launchd. Through
OpenCore (`mkopencore.py --own-net-entitlement KEY`) ours takes the place of Apple's, so configd
can't name cards there. That takes 0.05 s.

With an unchanged driver `net` starts configd with `uvm-ifname.dylib` loaded, which makes that one
kernel call and ends the process before configd's own code runs. This takes 2 to 9 s, because
configd's libraries have to be loaded, and needs SIP off in the guest, which the image has anyway.

Host side: `vmm/ci/uvmctl.py` (`exec`, `put`, `get`, `ping`, `wait-ready`, `proxy`). With
`--ready PORT` the agent connects to the host as soon as it runs, so nothing has to poll.

Build: `make` on macOS, `make CROSS=1 build/uvm-init-x86_64` elsewhere (ziglang from PyPI).
`make old` makes `build/old` for macOS 10.9 to 10.15 (Intel): other clock calls, `fork` for each program, an older message to
name the network card, no program of its own for the network. `ci/direct-boot.sh` and `hostbase/base-spec.sh recovery` see from the base which one it needs.

Tests on Linux: `test_net.py`, `test_dns.py`, and `make build/agent-linux && ./test_agent.py
"build/agent-linux agent"`.
