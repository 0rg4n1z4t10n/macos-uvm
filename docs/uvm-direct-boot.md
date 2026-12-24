# uvm on the direct-boot recovery base (Intel): design note

VM tool thread, 2026-12-24. Status of each part: **[done]** on branch claude/project-thread-nnsngh (compiles for Intel and
Apple silicon, Linux tests pass, never run end to end on a Mac), **[next]** what this stream builds now, **[ask]** what
another thread owns.

## The image

An image is a **recipe for the base** plus **our layers**, nothing else.

- **Base, never pushed.** Made on the user's Mac by `vmm/ci/mkbase.sh` from that Mac's own `BaseSystem.dmg` (its Recovery
  volume; Apple's recovery service if absent; `UVM_RECOVERY_DMG` to point at a file): `disk.img` (HFS+), `boot.kc`,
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
- **Later kinds:** `host` (an image from the Mac's own files, hostbase mode 2) is local-only, like the base: its disk holds
  Apple's files, so `uvm push` refuses it; live mode (`uvm run --host`) is a way to run, not an image.

## build

`uvm build -t NAME DIR` with `uvm.yaml`:

```yaml
from: recovery            # or recovery:15, recovery@sha256:HEX, or an image (its layers become read-only lower layers)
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
   agent, PAUSE, APFS clone of the layer, RESUME. A rebuild with no change boots nothing.
5. Only the base holds essential services. A step that needs one of Apple's services (codesign, hdiutil, defaults) runs
   after the agent's hand-over to launchd (`kill -USR1 1`), which the step names, e.g. `run: { command: ..., services: launchd }` [next].

## run, exec, shell, cp

Backend `vmm` = `uvm backend-vmm run --bundle DIR --control SOCKET` [done for the firmware path; next for direct boot]:

- **Start:** `uvm-vmm-core -A -H -P -u -w -W -c N -m M -s 0:0,hostbridge -s 3,virtio-blk,BASE -s 5..,virtio-blk,LAYER…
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
- **stop:** agent `shutdown`, then the VMM's power off after a timeout.
- **Network:** off by default; `uvm run --network` (and images that ask for it) runs the core through `sudo -n` until the
  root helper of docs/network-helper.md exists; I build that helper after the round trip works (PKG-installed LaunchDaemon,
  hands back a vmnet fd, VMM runs as the user).
- **-v DIR:TAG:ro** [done]: a 0600 HFS+ disk made from DIR at start, in a 0700 run folder, attached read-only, deleted when the
  VM ends; never in the image or the step cache. Read-write shares later.

## push and pull

- **push** [done, to extend]: only the layers and the config. Before any upload uvm prints every file of every layer, and
  refuses when
  - the image's base kind is local-only (`host`), or its disk.img would be uploaded (guard in Transfer);
  - `image.json` of the base or a layer marks a changed Apple file (`"changed": ["libnetwork"]`) [next];
  - a layer file is a Mach-O signed by Apple [done], or has the hash of a file in the base's `sources.sha256` [next: catches
    copies of Apple's files, signed or not].
- **pull** [done]: the layers come from the registry; the base is made on this Mac from the reference and checked: the dmg's
  SHA-256 must match, and the recipe must match the installed scripts; a different recipe is rebuilt locally from the same
  dmg (the base bytes never travel, so a newer recipe on the puller's Mac is fine). If Apple no longer serves that dmg and
  this Mac's Recovery volume has another build, uvm says so and names the build it has.

## Packaging

The PKG ships what mkbase.sh needs as installed files, not repo paths: `libexec/macos-uvm/base/` (mkbase.sh,
get-basesystem.sh, hostbase tools, the prebuilt guest programs uvm-pid1, uvm-init, agent, net, dns, disks, netkey.py) and
`uvm-vmm-core` with kcboot. No Apple file is in the PKG (the build already fails on any).

## What's missing in vmm/ (for the VMM and process 1 threads)

1. **Stable inputs for a direct boot** that uvm can pass: today direct-boot.sh reads env and VMDIR files. uvm will build the core
   command line itself (as above); please confirm the flag set and env names are stable, and tell me when they change.
2. **mkbase.sh as an installed tool**: it runs `make` in vmm/guest and vmm/hostbase and reads `$here/../...`. uvm needs it to
   take prebuilt binaries from a folder (`GUEST_BIN=`, `HOSTBASE_BIN=`) and write only to the target folder, and to print the
   recipe inputs (or a recipe hash) so uvm can key its cache.
3. **Firmware fallback with the HFS+ base**: does OpenCore + boot.efi start from mkbase.sh's HFS+ disk, or does the fallback
   need the APFS image (mkrecovery.sh, 4 min more)? If the latter, uvm makes the APFS image only when the direct boot fails twice.
4. **Layers in the guest**: the `disks` service mounts layers under /Volumes/NAME. uvm needs a convention for what a layer adds
   to the system: proposal: a layer may hold `uvm-layer.json` with `path` (folders put first on PATH for the agent's commands),
   `services` (launchd jobs to load after a hand-over) and `order`; process 1 reads them. Owner: process 1 thread.
5. **The writable layer during a build**: the agent's commands should get HOME/TMPDIR on the top layer and the RAM Data volume
   for everything else; confirm the agent takes `cwd` and `env` as uvm sends them (it does per agent.c).
6. **Ready signal**: confirm the agent connects to host vsock port 7071 by default in the base (`--ready 7071`), so uvm needs no
   polling; uvm falls back to pinging 7070.
7. **`changed` in image.json**: who writes it and its exact form, so push can refuse on it.

## Order of work

1. [next, no Mac] Agent compatibility test on Linux: build vmm/guest's agent for Linux and drive it with uvm's AgentClient
   (ping, exec with stdin/stdout/stderr and exit codes, tty, signal, put/get).
2. [next, no Mac] backend-vmm direct boot: command line builder, system-id per instance, deadline + one retry + logs, ready
   listener; unit tests with a fake core.
3. [next, no Mac] base from mkbase.sh (recipe hash, cache), push checks (sources.sha256, changed), `uvm cp`.
4. [Mac, one job, only when no vmm.yml/kernel.yml job waits and the Xcode, runner and edk2 streams have none] the round trip:
   build, push to ghcr.io/0rg4n1z4t10n/uvm-test-recovery, pull, run a command, exit code. I send you the layer's file list
   from that job before the first push.
