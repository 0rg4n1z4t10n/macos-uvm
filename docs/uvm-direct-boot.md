# uvm on the direct-boot recovery base (Intel): design note

VM tool thread, 2026-12-24. Status of each part: **[done]** on branch claude/project-thread-nnsngh (compiles for Intel and
Apple silicon, Linux tests pass, never run end to end on a Mac), **[next]** what this stream builds now, **[ask]** what
another thread owns.

## The image

An image is a **recipe for the base** plus **our layers**, nothing else.

- **Base, never pushed.** Made on the user's Mac by `vmm/ci/mkbase.sh` from that Mac's own `BaseSystem.dmg` (its Recovery
  volume; else Apple's whole update for that version, see below; `UVM_RECOVERY_DMG` to point at a file): `disk.img` (HFS+), `boot.kc`,
  `boot-uuid`, `image.json`, `sources.sha256`. Kept in `~/Library/Application Support/macos-uvm/cache/bases/<sha>-<recipe>/`.
- **Base reference in the config** (`config.base`, [done]): kind `apple-recovery`, SHA-256 and size of `BaseSystem.dmg`,
  macOS version and build, board ID for Apple's service, and the **recipe**: SHA-256 of the scripts, guest programs and
  switches that turn the dmg into the base (mkbase.sh, hostbase, vmm/guest binaries, PID1/TRIM/NETKEY settings). hostfs is
  byte-reproducible, so the same dmg and recipe give the same base on any Mac.
- **Layers** (`config.disks`, [done]): named disks, each an HFS+ volume, attached after the base in order. The guest's
  `disks` service mounts each under `/Volumes/NAME`. A build makes one writable layer (`uvmdata`); an image built `from:`
  another image keeps the parent's layers read-only below its own [next].
- **OCI:** manifest `artifactType application/vnd.uvm.vm.v1`, config `application/vnd.uvm.config.v1+json`, layers are the
  disks in 256 MiB chunks with `dev.uvm.disk.name`, empty chunks skipped, manifest annotation `dev.uvm.base` =
  `apple-recovery:15.8.3@sha256:…` [done]. Nothing new for registries, so a container runtime can reuse it later.
- **The base's source is a field of the recipe**, not a special case: `source: apple-recovery` (this Mac's Recovery volume or
  Apple's recovery service), `apple-installer` (BaseSystem.dmg out of the full installer package of the same build),
  `host-image` (hostbase mode 2 from this Mac's files) and `host-live` (hostbase mode 1). All end in the same thing: an HFS+
  base, boot.kc, boot-uuid and image.json. `host-image` and `host-live` bases are made of the Mac's own system, so push only
  allows layers above them when the puller's Mac can make the same base (same build), and says so; `host-live` is a way to
  run (`uvm run --host`), never built into an image's base.
- **What identifies a base** is the hash of mkbase's `sources.sha256` (every file taken, with its hash) plus the recipe, not
  the hash of the dmg it came from. Two different containers with the same files give the same base, so a dmg from another
  Apple source still counts as the same build.

## build

`uvm build -t NAME DIR` with `uvm.yaml`:

```yaml
from: recovery            # or recovery:15, recovery:15.0, recovery:24A335, recovery@sha256:HEX, or an image (its layers become read-only lower layers)
cpus: 4
memory: 4GiB
disk: 2GiB                # size of the new layer
provision:
  - copy: { src: ./tool, dst: bin/tool }      # paths under the layer, /Volumes/uvmdata
  - run: ./bin/tool --setup
```

1. Base: cached, or made with mkbase.sh (needs sudo once, about 1 min) [next: switch from mkrecovery.sh to mkbase.sh].
2. Layer: a fresh HFS+ disk from `hdiutil create` [done], or the cached disk of the last unchanged step.
3. Steps run in the booted VM through the vsock agent: `exec` for `run`/`script`, the agent's `put` op for `copy` [next;
   today they go through the serial shell at 1 MB/min].
4. Step cache [done]: key chained from the base reference, the layer size and each step; after each step: `sync` through the
   agent, PAUSE (OK once the VMM's processors stand still and every disk request is written and flushed: uvm sets
   `UVM_VMM_PAUSED` to `paused` in the VM's folder and waits up to 8 s for the core to make it), APFS clone of the layer, RESUME. A rebuild with no change boots nothing.
5. Only the base holds essential services. A step that needs one of Apple's services (codesign, hdiutil, defaults) runs
   after the agent's hand-over to launchd (`kill -USR1 1`), which the step names, e.g. `run: { command: ..., services: launchd }` [next].

## run, exec, shell, cp

Backend `vmm` = `uvm backend-vmm run --bundle DIR --control SOCKET` [done for the firmware path; next for direct boot]:

- **Start:** uvm calls `uvm-start` (vmm/tools/uvm-start.c, VMM thread), so the VMM's flags live in one place (coordinator's
  decision). What uvm needs from it is listed below under "What's missing in vmm/". Today it amounts to `uvm-vmm-core -A -H -P -u -w -W -c N -m M -s 0:0,hostbridge -s 3,virtio-blk,BASE -s 5..,virtio-blk,LAYER…
  -s 7,virtio-sock,guest_cid=3,path=VMDIR/vsock -s 31,lpc -l com1,stdio -f kcboot,boot.kc,BOOT_UUID,BOOT_ARGS`, with
  `UVM_VMM_SYSTEM_ID` from the instance's own `system-id` (made once at `uvm run`, kept with the instance),
  `UVM_VMM_SMC=1`, `UVM_VMM_FRESH_MEMORY=1`, `UVM_VMM_TRIM=1`, boot args as direct-boot.sh. The base disk is an APFS clone
  per instance, so a guest that writes to it never changes the cached base.
- **Deadline and one retry:** wait for the agent's ready connection (`--ready 7071`, host listens on the vsock socket for
  port 7071) within a deadline (default 30 s, `--start-timeout`); without it, save `serial.log` and `vmm.err` as
  `logs/attempt-1/` in the instance, power off (SIGQUIT, never SIGKILL), wait for the VMM process to end, start once more.
  Then the firmware path (trimmed BHYVE-min + OpenCore + boot.efi) as the last try [ask, below].
- **One VM at a time** for now (direct-boot.sh refuses a second); uvm checks before starting.
- **exec/shell/run COMMAND:** uvm's own agent client over vsock 7070. The guest agent's frames are uvm's (types 1 to 10,
  same JSON fields; it adds `put`/`get`, which uvm doesn't send yet). The serial-shell bridge stays only for the firmware
  fallback. `uvm cp` with put/get [next].
- **stop:** `sync` in the guest through the agent (at most 5 s), then the VMM's power off. A VM turned off without it loses its
  last seconds of writes to `disk.writes` and the work disk, and its system disk may need repair at the next start, so every
  clean stop of every backend (`uvm stop`, the end of `uvm run COMMAND` without `--rm`, a signal, the end of a build) syncs
  first, as do a build step before its check of the system disk and a layer before it is saved (`mount -u -r`, then PAUSE,
  whose fsync is the host's). `uvm kill` and `uvm stop -f` don't.
- **Network:** off by default; `uvm run --network` (and images that ask for it) runs the core through `sudo -n` until the
  root helper of docs/network-helper.md exists; I build that helper after the round trip works (PKG-installed LaunchDaemon,
  hands back a vmnet fd, VMM runs as the user).
- **-v DIR:GUEST_DIR[:ro]** [done]: the live folder as a virtio-fs device (`SHARES` for uvm-start, slots 24 to 30, seven at
  most); uvm mounts them all through the agent once that answers, with one `/usr/local/uvm/uvm-init share TAG GUEST_DIR
  [TAG GUEST_DIR]...` as root, outer folders first. It makes each folder as `uvm-init writable` does, then calls mount(2)
  itself with the UUID that Apple's driver has for the tag (vmm/guest/share.c), and falls back to `mount_virtiofs TAG
  GUEST_DIR` only where that fails; `mount_virtiofs` loads Foundation, 1 to 2.4 s the first time on GitHub's Macs. Two
  folders took 0.036 to 0.062 s there (KVM thread's script 054, seven VMs), against 1.5 to 5 s with `uvm-init writable` and
  `mount_virtiofs` for each; `uvm run --timing` prints it as `mount`. Never read-only: macOS checks
  nothing again in a folder it mounted read-only, so the VMM refuses the writes of a `:ro` folder instead. A tag instead of
  GUEST_DIR means `/Volumes/TAG` (the runner's `-v DIR:uvm-runner:ro`, a disk image copied at each start before, is such a
  folder now). GUEST_DIR can be any path. The guest's system disk starts read-only; the first folder that needs it has it mounted
  writable (hostfs leaves 6 GB of room in the volume, `room` in vmm/hostbase/base-spec.sh, with an empty tree of extended
  attributes and bit 31 of the volume's attributes, so that macOS writes neither that tree, up to 5 MB of zeros for recovery,
  nor the unused catalog nodes at that moment), and the VMM writes what changes
  to `disk.writes` in the instance's folder (uvm-vmm's `writes=`, given to uvm-start as `WRITES=PATH`), so the base stays as
  it is; push never reads it. See "What a VM keeps" below. What the Mac changes reaches the guest through the agent's `refresh`
  (docs/spec/agent-protocol.md) before each command. A base whose agent lacks `connect`, `refresh`, `writable` or `share` is made
  again before the VM starts: bases record their agent's features in `agent-features` (read
  from vmm/guest/agent.c when uvm makes the base, copied into the image's `boot/`), and an image without the file has an older
  base. `volumes:` in uvm.yaml works for `from: recovery` too.
- **-p** [done]: `PORTS` for uvm-start; exit 15 and a line in vmm.err when a port is taken. No second start then.
- **What a VM keeps** [done]: as docker's containers. The instance's folder holds `disk.writes` (the guest's changes to the
  read-only system disk) and `uvmwork.img` (the work disk at /Volumes/uvmwork, cloned from the empty template at the first
  start); both stay through stop, start and restart and go with `uvm rm` and `--rm`, which delete the folder. A new instance
  starts with neither, since an image's bundle has neither. The VMM's file says which disk it belongs to (its size and
  modification time, block_cow.c) and is emptied when that disk changed; so before each start uvm compares
  `disk.writes.json`, written beside it at the first start (the disk's size and modification time in ns, the base's hash and
  recipe), and the file's own trailer with the system disk as it is now (`DiskWrites.decide` in UVMCore). When pages were
  written and anything differs, the start is refused (`writes-mismatch`) with what happened, `uvm rm NAME` + `uvm run` to start
  fresh, or the file's path to delete to keep the instance without them. A base made again for shared folders
  (`remakeIfStale`) is refused the same way before it replaces the instance's disk. A file in which nothing was written is
  replaced without a word.
- **Builds** [done]: the build VM's `disk.writes` is in its temporary folder and is never part of the image. After each step
  uvm runs `sync` in the guest and counts the file's written pages (the bits of its map); if the step added any, the build
  fails with `build step N wrote to the system disk, outside /Volumes/uvmdata ...` before the step's layer is cached. Why
  this signal: the system disk is mounted read-only at boot and nothing of the guest writes to it until a folder on it is
  made writable (vmm/guest/writable.c), so after the boot the count stays 0; it is compared with the count after the boot
  all the same. It catches a remount of / by other means too, which watching for `uvm-init writable` in a step's command
  would miss, and it doesn't fail a step that runs `uvm-init writable` on a folder of the layer or of a volume in memory.
- **The run folder** `/tmp/uvm-UID/HASH` (short, for the vsock sockets' paths) holds only what lasts one run. uvm makes
  `/tmp/uvm-UID` with mode 0700 and uses it only when `lstat` shows a real folder of this user's that others can't open;
  a symbolic link, a file, another user's folder or one with group or other bits is refused (`unsafe-run-folder`), as for
  the control sockets that fall back there (`RunFolder.ensure` in UVMCore).

## push and pull

- **push** [done, to extend]: only the layers and the config. Before any upload uvm prints every file of every layer, and
  refuses when
  - the image's base kind is local-only (`host`), or its disk.img would be uploaded (guard in Transfer);
  - `image.json` of the base or a layer marks a changed Apple file (`"changed": ["libnetwork"]`) [next];
  - a layer file is a Mach-O signed by Apple [done], or has the hash of a file in the base's `sources.sha256` [next: catches
    copies of Apple's files, signed or not].
- **pull** [done]: the layers come from the registry; the base is made on this Mac from the reference and checked against the
  image's `sources.sha256` hash; a different recipe version is rebuilt locally from the same files (the base bytes never
  travel, so a newer recipe on the puller's Mac is fine).

### When the base's build can't be had any more

Apple's recovery service offers one build for a board ID, often not the newest and never an older one on request. Apple's
software update server keeps the whole update of nearly every build since 11.0.1, and each holds that build's recovery system.
uvm carries a table of them (`Sources/UVMCore/RecoveryCatalogTable.swift`: version, build, size, SHA-256 and address of each).
The table is made on GitHub's Linux machines: `compat/ci/catalog.py` on branch `claude/project-thread-yqp5jv` takes the addresses
that The Apple Wiki lists for a major release, reads the recovery system out of each update, checks Apple's signature, and prints
version and build as the recovery system itself says them, size and SHA-256; `compat/ci/catalog-table.py` writes the Swift file.
The wiki only tells where to look; every value comes from the file that Apple signed.
uvm looks, in order, and stops at the first that gives the same files:

1. The base cache, and this Mac's own Recovery volume (no download; most pulls on a Mac that built the image end here).
2. Apple's whole update from the table [done]. The update is a zip of 11 to 18 GB; uvm reads only the parts it needs, in
   ranges: the list of the zip's files, `BaseSystem.chunklist` and the recovery system, 0.7 to 1.5 GB. Apple's signature on
   the chunk list is checked before the download, each chunk after it, and at the end the SHA-256 of the table.
   Why this and not the installer (`InstallAssistant.pkg`): Apple took the installers of every first build of 11 to 26 off
   its server and left the updates; and the installer holds the recovery system in a compressed disk image, so all of it
   would have to be downloaded.
3. For an image whose recovery system isn't in the table: Apple's recovery service, for each board ID known to offer that
   macOS version (chunk list and Apple's signature checked).
4. What the user added with `uvm recovery add FILE`, for versions Apple no longer offers: an installer app,
   `InstallAssistant.pkg`, `InstallESD.dmg` or `BaseSystem.dmg` with its chunk list. uvm finds the recovery system in it, checks
   Apple's signature as for a download, and keeps a copy in its cache, where step 1 finds it. The manifest names the version
   or build, never the file, so it is the same for everybody.
5. A file the user points at (`UVM_RECOVERY_DMG`, `--base-dmg`), for example kept from an earlier pull on their own Mac. uvm never
   uploads or shares it.
6. Otherwise a clear error, exit code 3: the build needed, where uvm looked, the builds this Mac can make, and the two ways on:
   `uvm pull --base-build 24H241` takes a neighbouring build explicitly (same macOS major and minor only; the instance records
   which base it really runs on, and `uvm inspect` shows both), or rebuild the image from its uvm.yaml on a build that is still
   available. Never a silent substitute: reproducible means the same files or a refusal.

Image authors keep images pullable by rebuilding them when Apple moves on; CI can do it on a schedule, and the manifest's
`dev.uvm.base` says which build each tag needs.

## Packaging

The PKG ships what mkbase.sh needs as installed files, not repo paths: `libexec/macos-uvm/base/` (mkbase.sh,
get-basesystem.sh, hostbase tools, the prebuilt guest programs uvm-pid1, uvm-init, agent, net, dns, disks, netkey.py) and
`uvm-vmm-core` with kcboot. No Apple file is in the PKG (the build already fails on any).

## What's missing in vmm/ (for the VMM and process 1 threads)

1. **uvm-start as the one way to start a VM** (decided). What uvm needs from it:
   - runs from an installed folder: finds uvm-vmm-core and direct-boot.sh beside itself, never in the repo;
   - extra disks: `DISKS=PATH[:ro],...` (or arguments), attached in order after the base, read-only where marked;
   - the base disk path and the VM folder as now; CPUS, MEM, NET, FRESH_MEMORY, TRIM as now; `VSOCK` path in VMDIR as now;
   - stays the parent of the VMM (or execs it) so that uvm owns one process, and prints machine-readable events, one JSON
     line each on a file descriptor uvm names (`EVENTS_FD=3`): `started` (pid, time), `exited` (code, signal, time);
   - exit codes that tell apart: bad arguments or missing files, the VMM failed to start, the guest powered off, the guest
     reset or panicked, killed;
   - a graceful stop and a power off uvm can send (signals as direct-boot.sh's --stop uses are fine, documented);
   - serial output to a file uvm names, so uvm keeps it with the instance.
   Assumption until it lands: uvm runs `uvm-start BASE VMDIR` with the env above and reads `uvm-vmm.pid` and `serial.log` from VMDIR.
2. **mkbase.sh as an installed tool** (assumption until answered: uvm runs it from libexec with prebuilt binaries beside it): it runs `make` in vmm/guest and vmm/hostbase and reads `$here/../...`. uvm needs it to
   take prebuilt binaries from a folder (`GUEST_BIN=`, `HOSTBASE_BIN=`) and write only to the target folder, and to print the
   recipe inputs (or a recipe hash) so uvm can key its cache.
3. **Firmware fallback with the HFS+ base** (assumption until answered: the fallback needs the APFS disk, made only after two failed direct boots): does OpenCore + boot.efi start from mkbase.sh's HFS+ disk, or does the fallback
   need the APFS image (mkrecovery.sh, 4 min more)? If the latter, uvm makes the APFS image only when the direct boot fails twice.
4. **Layers in the guest** (assumption until answered: layers are plain disks under /Volumes/NAME, nothing more): the `disks` service mounts layers under /Volumes/NAME. uvm needs a convention for what a layer adds
   to the system: proposal: a layer may hold `uvm-layer.json` with `path` (folders put first on PATH for the agent's commands),
   `services` (launchd jobs to load after a hand-over) and `order`; process 1 reads them. Owner: process 1 thread.
5. **The writable layer during a build**: the agent's commands should get HOME/TMPDIR on the top layer and the RAM Data volume
   for everything else; confirm the agent takes `cwd` and `env` as uvm sends them (it does per agent.c).
6. **Ready signal**: confirm the agent connects to host vsock port 7071 by default in the base (`--ready 7071`), so uvm needs no
   polling; uvm falls back to pinging 7070.
7. **`changed`** (answered): the control channel thread's builder writes `"changed": [...]` under `"disk"` in image.json (empty
   list otherwise) and `/usr/local/uvm/changed` inside the image. Push refuses any non-empty list, from either place.

## Order of work

1. [next, no Mac] Agent compatibility test on Linux: build vmm/guest's agent for Linux and drive it with uvm's AgentClient
   (ping, exec with stdin/stdout/stderr and exit codes, tty, signal, put/get).
2. [next, no Mac] backend-vmm direct boot: command line builder, system-id per instance, deadline + one retry + logs, ready
   listener; unit tests with a fake core.
3. [next, no Mac] base from mkbase.sh (recipe hash, cache), push checks (sources.sha256, changed), `uvm cp`.
4. [Mac, one job, only when no vmm.yml/kernel.yml job waits and the Xcode, runner and edk2 streams have none] the round trip:
   build, push to ghcr.io/0rg4n1z4t10n/uvm-test-recovery, pull, run a command, exit code. I send you the layer's file list
   from that job before the first push.
