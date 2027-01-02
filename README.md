# macos-uvm

Isolated, reproducible macOS VMs that work like containers: build them from a
manifest, push and pull them from any OCI registry (GHCR included), run them
interactively like `docker run`, and use them as ephemeral GitHub Actions
runners (see [runner/](runner/README.md)).

Apple's `container` tool only runs Linux guests, so macos-uvm runs macOS on
Virtualization.framework and gives it a container-style workflow. Every run is
an APFS copy-on-write clone of the image, so starting one costs no disk space
and nothing carries over between runs.

## Install

Download `macos-uvm-<version>.pkg` from the
[latest release](https://github.com/0rg4n1z4t10n/macos-uvm/releases/latest)
and open it. It installs `uvm`, `uvm-runner` and the guest agent into
`/usr/local`. Needs macOS 14 or later: an Apple silicon Mac for full macOS
images, or an Intel Mac for images on the macOS recovery base (below).

For Apple silicon there is also a preview of what comes next, `macos-uvm-apple-silicon-preview-<version>.dmg` in the same release: an app that starts macOS in
about 0.2 s and shows the VM's Terminal, Safari and other apps in windows of the Mac ([README](arm64-boot-test/app/preview.md)).

## Use

```sh
uvm pull ghcr.io/0rg4n1z4t10n/macos-minimal:latest
uvm run --rm ghcr.io/0rg4n1z4t10n/macos-minimal:latest -- sw_vers   # like docker run --rm
uvm run -d --name dev ghcr.io/0rg4n1z4t10n/macos-minimal:latest      # background
uvm shell dev                                                        # interactive login shell
uvm exec dev -- xcodebuild -version                                  # stdin/stdout/exit code pass through
uvm run --graphics --name gui IMAGE                                  # with a window
uvm cp ./project dev:/Users/admin/                                   # files or folders, both ways, docker cp's rules
uvm ls                                                               # BOOT column = seconds to agent ready
uvm stop dev && uvm start dev                                        # boots dev's own disk again (uvm restart dev)
uvm stop dev && uvm rm dev
```

`uvm run --timing` prints how long cloning, starting and booting took.
`uvm bench IMAGE` measures start, share, two-VM, stop and build-cache times on
your Mac.

The PKG also installs the example manifests: `uvm build --example minimal -t NAME`
builds the trimmed base, `uvm build --example runner -t NAME` the runner image
(files in /usr/local/share/macos-uvm).

Shared folders: `-v HOST_DIR:GUEST_DIR[:ro]` is the live folder, to read and write
unless `:ro` is there. With `-v HOST_DIR[:TAG][:ro]` it is at
`/Volumes/My Shared Files/TAG` (`/Volumes/TAG` on the macOS recovery base). Up to seven
per VM on Intel. GUEST_DIR can be any folder of the guest (`-v .:/src`); uvm makes it if it is
missing, and what that writes to the guest's system disk stays with the VM, never in the image. On Intel
one command in the guest (`uvm-init share`) makes and mounts all of a VM's folders: 0.04 to 0.06 s for two
on GitHub's Macs, where `mount_virtiofs` took 1.5 to 5 s. What the Mac changes shows in the guest's next command; a new small file costs 7 to 22 ms there,
and after thousands of files change at once a command may still see some old ones for up to
about 15 s. An image whose base predates shared folders gets its base made again, once, at
the first `-v`.

Ports: `-p 8080:80` publishes the guest's TCP port 80 at the Mac's
127.0.0.1:8080, without a network card or `sudo`. Unlike docker's it is not on every
network interface unless you write `-p 0.0.0.0:8080:80`. `-p 80` takes any free port;
`uvm port NAME` and `uvm ps` say which. No UDP. On Apple silicon the image needs an
agent of this version: build older images again.

`ports:` and `volumes:` in uvm.yaml, written the same way, are what `uvm run` uses for
the image without being asked. They stay with the image on the Mac that built it
and never go to a registry: an image that you pull opens no port and shares no folder
unless you say so with `-p` and `-v`. `uvm build` says so when a uvm.yaml has them.

## Build images

```yaml
# uvm.yaml
from: ipsw:latest            # or ipsw:<url|path>, disk:<bundle dir>, or an image reference
cpus: 4
memory: 4GiB
disk: 48GiB
user: { name: admin, password: admin, autologin: false }
ports: ["8080:80"]           # run options of this Mac, not pushed (see "Shared folders")
volumes: [".:/src:ro"]
provision:
  - offline: ./strip.sh      # host-side, guest Data volume at $UVM_DATA, before boot
  - disable: [system/com.apple.metadata.mds, user/com.apple.Siri.agent]
  - run: softwareupdate --schedule off
  - script: ./install-tools.sh
  - copy: { src: ./files, dst: /usr/local/share/files }
  - reboot: true
```

```sh
uvm build -t ghcr.io/0rg4n1z4t10n/macos-minimal:latest .
uvm push ghcr.io/0rg4n1z4t10n/macos-minimal:latest
```

- `from: ipsw:...` installs macOS with no clicks: the guest disk is mounted on
  the host and the user, SSH, sudo and `uvm-agent` are set up offline
  (this one step asks for your password via sudo).
- Every step's result is cached as a disk snapshot (the guest syncs and pauses
  for an APFS clone; no memory state is kept). Rebuilding boots the last
  unchanged step's disk and runs only what changed; a build where nothing
  changed is a cache lookup. `--no-cache` ignores it, `uvm prune --build-cache`
  clears it.
- `offline` and `disable` steps are how a slim base is made: services are
  removed or switched off before the image is ever booted for real.
  See [examples/minimal](examples/minimal/uvm.yaml) and
  [examples/runner](examples/runner/uvm.yaml).
- `uvm import DIR NAME` adds a VM bundle made elsewhere (config.json, disk.img,
  nvram.bin) as an image; `from: disk:DIR` builds on one directly.

## Intel Macs: images on the macOS recovery base

On Intel Macs uvm starts a small macOS made from the Mac's own recovery system by
direct kernel boot: no firmware, no boot loader, our own first process and a
control agent over vsock. A command answers about 2.5 to 5.5 s after the VM's start
on GitHub's Intel runners, which are VMs themselves.

```yaml
# uvm.yaml
from: recovery               # this Mac's recovery; recovery:15, recovery:15.0, recovery:24A335 or recovery@sha256:HEX to pick one
disk: 1GiB                   # size of the image's own layer
layer:
  path: [bin]                # folders of the layer put first on PATH
provision:
  - copy: { src: ./hello.sh, dst: bin/hello.sh }   # paths in the layer, /Volumes/uvmdata in the guest
  - run: chmod 755 bin/hello.sh
```

```sh
uvm build -t ghcr.io/ORG/hello:1 .     # the first build makes the base once (about 2 minutes, needs sudo)
uvm run --rm ghcr.io/ORG/hello:1 -- hello.sh
uvm run -d --name h ghcr.io/ORG/hello:1 && uvm cp ./in.txt h:/Volumes/uvmwork/in.txt
uvm push --dry-run ghcr.io/ORG/hello:1  # lists every file that would leave this Mac
uvm push ghcr.io/ORG/hello:1
```

- **No file of Apple's leaves your Mac.** An image holds only its own layers and the
  name and SHA-256 of the Apple recovery it needs. Each Mac makes the base itself from
  its Recovery volume. `uvm push` lists every file it would upload and refuses a
  layer that holds a file of the base's (by contents or path) or anything under
  `System/Library` or `dyld`. At the end of a build zeros are written over a layer's
  free space, so nothing a step deleted is left in it.
- The image's layers are read-only in a VM. Each VM gets its own empty writable disk,
  `/Volumes/uvmwork`, at its first start. As with docker's containers, what a VM writes
  stays with it through `uvm stop`, `uvm start` and `uvm restart`, and goes with `uvm rm`
  or `--rm`: `/Volumes/uvmwork`, and its changes to the system disk (any folder made
  writable with `/usr/local/uvm/uvm-init writable DIR`, which `-v`'s `uvm-init share` does for its folder),
  kept in `disk.writes` in the VM's folder. A new `uvm run` starts with neither. If the
  VM's system disk has been replaced since (its base made again), `uvm start` refuses
  rather than lose those changes, and says how to start fresh. A layer with `writable: true` is
  given to each start of a VM as its own clone, read-write, thrown away when the VM stops;
  such an image gets no `/Volumes/uvmwork`.
- The base starts none of Apple's services, even after the switch to Apple's launchd
  (`kill -USR1 1`): only uvm's own jobs are in its list, and Apple's job files are kept
  aside in `System/Library/LaunchDaemons.uvm-disabled`. An image names the ones it needs:
  `services: [runner]` names layers of Apple's services by recipe (`vmm/recovery/services`),
  and `services: [all]` gives every job of recovery's list.
  Each Mac makes them from its own base and keeps them in its cache; an image carries
  only the names, `uvm pull` makes them again, and `uvm push` refuses an image that
  holds one. They are attached read-only at every start, after the image's own layers,
  and launchd loads them when it takes over.
- `boot-args: [debug=0x100]` adds kernel boot arguments to every start of the image and
  its build steps; `uvm run --boot-arg ARG` adds more for one VM, after the image's.
  They come after the VMM's own, and uvm keeps the `uvm.*` arguments for itself.
- **Any macOS from 11 to 26.** `recovery:15` takes the newest 15 that uvm knows, `recovery:15.0` exactly 15.0 and
  `recovery:24A335` that build. What isn't on this Mac comes from Apple, about 0.7 to 1.5 GB, read out of Apple's own
  update for that version and checked against Apple's signature. A version that uvm can't get is refused, with the
  nearest ones named; uvm never takes another one instead.
- Build steps run in the VM through the agent; every step's layer is cached. Only the
  layer (`$UVM_DATA`, `/Volumes/uvmdata`) goes into the image, so a step that writes
  to the system disk (after `uvm-init writable /opt`, say) fails with a hint instead of
  losing its files.
- Making the base needs `sudo` (it reads the Recovery volume); running a VM doesn't,
  except with a network card (`NET=1`), which needs root for now.
- For speed the guest runs with some of the stock kernel's security checks off. Code
  signing checks are off by default: the kernel runs programs whatever their signature,
  signed by a developer, ad hoc or not at all. `uvm run --code-signing-checks`, or
  `code-signing-checks: true` in uvm.yaml for every start of an image and its build
  steps, turns them back on; programs signed by a developer then also need Apple's
  services in the image (`layer: {services: ...}`). System Integrity Protection, Apple's
  own signature on the shared library cache and a few others have no switch yet. Every
  check is in [docs/boot-decisions.md](docs/boot-decisions.md), "Protections that are off by default".

## Registries

References always include the registry (`ghcr.io/org/name:tag`); names
without one are local only. Credentials come from `UVM_REGISTRY_USERNAME` /
`UVM_REGISTRY_PASSWORD`, `GITHUB_TOKEN` (for ghcr.io), `uvm login` (Keychain)
or `~/.docker/config.json`.

Images are OCI image manifests with artifactType `application/vnd.uvm.vm.v1`:
a JSON config, the disk in 256 MiB LZ4 chunks (all-zero chunks are left out
and come back as holes), and the NVRAM. The same image always pushes to the
same digest, and `uvm pull` is a no-op when the digest hasn't changed. Tart
images (ghcr.io/cirruslabs/...) can be pulled too (experimental). Details:
[docs/spec/oci-image.md](docs/spec/oci-image.md); where the docs and
`Sources/UVMCore/OCI.swift` differ, the code is right.

## Commands

| | |
|---|---|
| `run`, `exec`, `shell`, `cp`, `stop`, `kill`, `wait`, `rm`, `ls` (`ps`), `ip`, `logs` | instances |
| `build`, `pull`, `push`, `images`, `tag`, `rmi`, `inspect`, `import` | images |
| `login`, `logout`, `prune` | housekeeping |

Exit codes: 0 ok, 1 failure, 2 usage, 3 not found, 4 name in use,
75 macOS VM limit reached (Apple allows two macOS VMs per Mac). `uvm run`
and `uvm exec` with a command exit with the command's status.

The flags follow docker's where they mean the same: `run -d IMAGE -- COMMAND` runs
the command in the background and `uvm logs [-f] [-n N] NAME` prints its output;
`-e`, `--env-file`, `-w`, `-u`, `-t`, `-i` on `run` and `exec`; `exec -d`; `ps -a -q`;
`images -q`; `stop -t SECONDS`; `rmi -f`; `wait NAME` prints the command's exit status.

State lives in `~/Library/Application Support/macos-uvm` (`UVM_HOME` to move it).

## Development

`swift build && swift test` (macOS 14+, Xcode 16). The core, the guest agent
and the registry code also build and test on Linux:
`docker run --rm -v $PWD:/src -w /src swift:6.0-noble swift test`. CI runs both
on GitHub's hosted runners, which can't boot VMs; booting is tested with
`scripts/bench.sh` on a real Mac. Changing `VERSION` on master publishes a
release with the PKG automatically.

Layout: `Sources/UVMCore` (store, manifests, OCI, agent protocol; portable),
`Sources/UVMVirtualization` (VM lifecycle, install, build; macOS),
`Sources/uvm` (CLI), `Sources/uvm-agent` (guest agent, vsock port 7070),
`runner/` (uvm-runner, Go), `docs/` (design notes).

Intel and Apple silicon are two targets of one code base. `vmm/hv` is the VMM of both: Intel's is built by its Makefile,
Apple silicon's devices (`vmm/hv/src/modern`) into `arm64-boot-test`'s `uvm-start`. The processor, firmware and PCI host
are each target's own. Both build from:

| Shared | Where |
|---|---|
| The guest's first process, agent and network (`uvm-init`), and `hostfs`, which writes disks | `vmm/guest`, `vmm/hostbase` |
| Virtqueues and the virtio disk, network card and vsock, with their block files | `vmm/hv/src/lib` |
| The device tests' queue driver and vsock tests | `vmm/hv/tests` (Apple silicon's devices: `tests/modern`) |
| What `uvm-start` promises `uvm`: exit codes, events, disks | `vmm/tools/uvm-start-contract.h` |
| The kernel's driver list | `vmm/hv/src/lib/firmware/kctrim.c` |

Change these for both targets: code that only one needs is selected by `__arm64__` in the guest, and in the devices by
`UVM_VIRTIO_MODERN` and `xhyve/uvm_target.h`, which each target has its own of. After a change to `vmm/guest`, run
`apple-silicon-parts.yml` and name its result in `arm64-boot-test/linux/parts`: the Linux build of Apple silicon's
programs can't make `arm64e` itself.

[docs/credits.md](docs/credits.md) lists the open source and research that this
project is built on or learned from.

## Licence

macos-uvm is licensed under the Apache License 2.0 (`LICENSE`). Parts adapted from other
projects keep their own licences and notices: the VMM in `vmm/hv` (hyperkit, xhyve, bhyve), and the
firmware and boot parts built from edk2, OpenCore, Lilu and VirtualSMC; Yams and the other libraries
linked into `uvm` keep theirs too. `packaging/licenses/NOTICE.md` lists each one, `REUSE.toml` names every file that
isn't Apache-2.0, and the PKG installs their texts.
