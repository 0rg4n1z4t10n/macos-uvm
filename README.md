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
`/usr/local`. Needs an Apple silicon Mac with macOS 14 or later.

## Use

```sh
uvm pull ghcr.io/0rg4n1z4t10n/macos-minimal:latest
uvm run --rm ghcr.io/0rg4n1z4t10n/macos-minimal:latest -- sw_vers   # like docker run --rm
uvm run -d --name dev ghcr.io/0rg4n1z4t10n/macos-minimal:latest      # background
uvm shell dev                                                        # interactive login shell
uvm exec dev -- xcodebuild -version                                  # stdin/stdout/exit code pass through
uvm run --graphics --name gui IMAGE                                  # with a window
uvm ls                                                               # BOOT column = seconds to agent ready
uvm stop dev && uvm rm dev
```

`uvm run --timing` prints how long cloning, starting and booting took.
`uvm bench IMAGE` measures start, share, two-VM, stop and build-cache times on
your Mac.

The PKG also installs the example manifests: `uvm build --example minimal -t NAME`
builds the trimmed base, `uvm build --example runner -t NAME` the runner image
(files in /usr/local/share/macos-uvm).

Shared folders: `-v HOST_DIR[:TAG][:ro]` shows up in the guest at
`/Volumes/My Shared Files/TAG`.

## Build images

```yaml
# uvm.yaml
from: ipsw:latest            # or ipsw:<url|path>, disk:<bundle dir>, or an image reference
cpus: 4
memory: 4GiB
disk: 48GiB
user: { name: admin, password: admin, autologin: false }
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
| `run`, `exec`, `shell`, `stop`, `rm`, `ls`, `ip`, `logs` | instances |
| `build`, `pull`, `push`, `images`, `tag`, `rmi`, `inspect`, `import` | images |
| `login`, `logout`, `prune` | housekeeping |

Exit codes: 0 ok, 1 failure, 2 usage, 3 not found, 4 name in use,
75 macOS VM limit reached (Apple allows two macOS VMs per Mac). `uvm run`
and `uvm exec` with a command exit with the command's status.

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

[docs/credits.md](docs/credits.md) lists the open source and research that this
project is built on or learned from.
