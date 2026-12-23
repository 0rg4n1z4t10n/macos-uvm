# macos-uvm design

Status: proposed, v0. Read [research.md](research.md) for the evidence behind each decision.

## Goals

1. A macOS environment that is **isolated** (a full VM per run, nothing shared with the host or other runs) and
   **reproducible** (built from a manifest with pinned inputs, identified by an OCI digest).
2. **Registry-native:** `uvm push` / `uvm pull` against any OCI registry, GHCR by default.
3. **Interactive use like Docker:** `uvm run --rm -it IMAGE`, `uvm exec`, volumes, port forwarding.
4. **Ephemeral GitHub Actions runners:** one fresh VM per job, registered just in time, destroyed afterwards.
5. Releases built and published only by GitHub Actions; users install a prebuilt PKG.

Non-goals for v1: Linux guests, Intel hosts, more than two macOS VMs per host, GUI app.

## Components

```
                         +-------------------------------+
  Uvmfile ──uvm build──▶ |  content store (blobs, bases) | ◀──uvm pull── OCI registry (GHCR)
                         +-------------------------------+ ──uvm push──▶
                                      │ clone (APFS clonefile or DiskImageKit overlay)
                                      ▼
  uvm run / exec ───▶ uvmd (LaunchDaemon, owns the 2 VM slots) ───▶ VM ── vsock ── uvm-agent (in guest)
                                      ▲
  uvm-runnerd (scale-set listener) ───┘   GitHub: scale set, JIT config, job
```

| Component | Language | Runs as | Responsibility |
|---|---|---|---|
| `uvm` | Swift 6 | user | CLI: build, push, pull, run, exec, ps, stop, rm, images, rmi, login, inspect |
| `uvmd` | Swift 6 | LaunchDaemon (root) with `com.apple.security.virtualization` | Owns VMs and the two-slot semaphore, content store, networks. Local API on a Unix socket |
| `uvm-agent` | Swift 6 | LaunchDaemon inside the guest | Exec, file copy, readiness, runner bootstrap, over virtio-vsock |
| `uvm-runnerd` | Go (uses `actions/scaleset`) | LaunchDaemon | Listens to GitHub scale sets and asks `uvmd` for VMs |

Why a daemon: Virtualization.framework VMs die with their process, and slot accounting must be global (the CLI,
image builds and runners all compete for the same two slots). The CLI is a thin client; `uvm run` without the daemon
can fall back to running the VM in-process for development.

Why Go for the runner listener: `actions/scaleset` is GitHub's own client for the scale-set protocol and will track
protocol changes. Reimplementing it in Swift would be ours to maintain. `uvm-runnerd` talks to `uvmd` over the same
local API as the CLI.

## Paths

Per Pedro's preference, everything lives in app-specific locations:

| What | Path |
|---|---|
| Daemon config | `/Library/Application Support/uvm/config.yaml` |
| Runner config | `/Library/Application Support/uvm/runners.yaml` |
| Content store, VMs, logs | `/Library/Application Support/uvm/{blobs,bases,vms,logs}` (must be APFS, one volume, for clones) |
| Local API socket | `/var/run/uvm/uvmd.sock` (group `uvm`) |
| CLI user settings and registry auth | `~/Library/Application Support/uvm/` (credentials in the login keychain) |
| GitHub App key | System keychain item `uvm.github-app` |

## Images and clones

- **Content store:** registry blobs by digest under `blobs/sha256/`. A pulled or built image is unpacked once into
  `bases/<manifest-digest>/` (disk, aux storage, config), marked read-only, and never booted directly.
- **Clone on macOS 26:** `clonefile(2)` of the base disk into `vms/<id>/disk.img` (instant, copy-on-write at the APFS
  level) plus a copy of aux storage.
- **Clone on macOS 27:** DiskImageKit stack, shared read-only base plus a per-VM ASIF overlay. This is also how
  layered (multi-stage) images are composed without flattening.
- **Per clone:** new random MAC address. The machine identifier is kept from the image (Tart does the same and runs two
  clones side by side); generating a fresh one per clone is an open item to test, because some guest state is tied to
  it.
- **Garbage collection:** `uvm image prune` removes bases with no tag and no running VM, then unreferenced blobs.

## Manifest

The `Uvmfile` is declarative YAML. Full spec: [spec/manifest.md](spec/manifest.md). Example:

```yaml
apiVersion: uvm/v1alpha1
kind: Image
name: ghcr.io/0rg4n1z4t10n/macos-uvm/runner
tags: ["27.2-xcode27"]
from:
  image: ghcr.io/0rg4n1z4t10n/macos-uvm/base:27.2@sha256:...
hardware: { cpus: 4, memory: 8GiB, disk: 100GiB }
provision:
  - script: scripts/xcode.sh
    env: { XCODE_VERSION: "27.1" }
  - script: scripts/actions-runner.sh
  - reboot: true
```

`uvm build` resolves every input to a digest and writes `Uvmfile.lock` next to the manifest. With the lock present,
builds use exactly those inputs; `uvm build --update` refreshes it. The image config records the manifest digest, the
lock and the `uvm` version, so any image can be traced back to its inputs.

**Build flow:** clone the `from` image (or install from IPSW), boot headless, wait for the agent, run steps in order
(each step's output streamed and logged), shut down cleanly, then layerize. On a macOS 27 host each step group can
become its own ASIF overlay layer; by default the result is flattened so macOS 26 hosts can run it.

**Base images from IPSW:** needs host and guest on macOS 27, using `VZMacGuestProvisioningOptions` (user, auto-login,
SSH). The first steps copy `uvm-agent` in through a virtio-fs share and install it over SSH; after that everything
uses the agent. For macOS 26 guests, start `from:` an existing image, including Tart images through the importer.

## OCI format

Full spec: [spec/oci-image.md](spec/oci-image.md). Summary:

- OCI image manifest, `artifactType: application/vnd.uvm.vm.v1`.
- Config blob `application/vnd.uvm.config.v1+json`: platform, hardware model, CPU/memory/display defaults, disk size,
  OS version and build, chunk map (which chunk covers which offset, which are holes), provenance.
- Layers: disk chunks `application/vnd.uvm.disk.chunk.v1+lz4` (256 MiB uncompressed, fixed offsets, zero chunks
  omitted), aux storage `application/vnd.uvm.auxstorage.v1`, optional ASIF overlay chunks.
- Annotation `org.opencontainers.image.source` links the GHCR package to the repository.
- Pull is resumable and parallel, skips chunks whose uncompressed digest already exists locally, and writes sparse files.
- `uvm pull` also accepts Tart images and converts them on the way in.
- Images are signed by the publishing workflow with cosign keyless (GitHub OIDC), stored as OCI referrers.
  `uvm pull --verify` checks the signature against the workflow identity.

## Guest agent

Full spec: [spec/agent-protocol.md](spec/agent-protocol.md). The agent is a LaunchDaemon in the guest that listens on
virtio-vsock port 7070. The host connects through `VZVirtioSocketDevice`, so the agent works before networking is up
and with networking switched off. It supports readiness, exec (stdio streams, TTY, signals, window size), file copy,
environment, shutdown, clock sync, and runner bootstrap. SSH stays available as a fallback for debugging.

## Interactive use

```
uvm run --rm -it ghcr.io/0rg4n1z4t10n/macos-uvm/runner:27.2       # shell in a fresh VM, deleted on exit
uvm run -d --name dev -v ~/src:/Users/admin/src -p 8080:80 IMAGE   # detached, volume, port
uvm exec -it dev zsh
uvm run --gui IMAGE                                                 # opens a VZVirtualMachineView window
uvm stop dev && uvm rm dev
```

- `--rm` deletes the clone when the command exits; without it the VM stays as a named container-like instance.
- Volumes: virtio-fs share; the agent runs `mount_virtiofs <tag> <guest path>` so the guest sees the requested path.
- Ports: vmnet port forwarding on macOS 26+.
- `--cpus`, `--memory`, `--env`, `--env-file`, `--user` mirror Docker.

## Networking and isolation

- Default: one vmnet shared-mode (NAT) network per VM, so VMs cannot reach each other.
- Option `--network none`, and a host-level filter that blocks guest traffic to the host's private ranges
  (RFC 1918, link-local) while allowing the internet. This matters for public-repo runners.
- No host directories are shared unless `-v` asks for one. Runners get none.
- Clipboard, USB and Apple Account are off.

## Ephemeral GitHub runners

Full detail: [runners.md](runners.md). In short:

1. `runners.yaml` names scale sets: GitHub org or repo, runner group, image reference pinned by digest (or a tag that
   `uvm-runnerd` re-resolves on a schedule), CPU/memory, and how many warm VMs to keep (0-2).
2. `uvm-runnerd` creates the scale set with max capacity 2 minus slots reserved for builds, and long-polls.
3. **Warm pool:** it keeps up to N clones booted, agent ready, runner not registered. A warm VM has never run a job,
   so using it is still ephemeral.
4. On demand (`TotalAssignedJobs`), it takes a warm VM (or clones and boots a new one), asks GitHub for a JIT config,
   sends it to the agent, and the agent starts `run.sh --jitconfig` as the runner user.
5. When the runner exits, `uvmd` stops and deletes the VM and refills the pool. A watchdog enforces a job timeout and
   removes the GitHub runner if a VM dies first.

Workflows use `runs-on: <scale set name>`.

## CI and releases (this repository)

- **Hosted macOS runners (`macos-26`, arm64):** build the Swift package, run unit tests, run OCI push/pull tests
  against a local `zot` registry binary, build the PKG. They cannot boot a VM.
- **Release:** on a tag or a `VERSION` bump on main, the workflow builds, packages and publishes the GitHub Release with
  the PKG. Versions start at 0.0.1. Unsigned unless Pedro adds signing secrets later.
- **Image pipeline (`images.yml`):** runs on a self-hosted runner on Pedro's Mac with label `uvm-builder`, on push to
  `images/` on main and weekly. It runs `uvm build` and `uvm push` on the host itself, because macOS guests cannot nest.
  Builds take one of the two VM slots through `uvmd`. Fork PRs never run it.
- **E2E tests:** same self-hosted host, a smoke test that pulls, runs `uvm run --rm IMAGE sw_vers`, and checks exit codes.

One-time manual steps, because GitHub and macOS require a person: install the PKG on the host Mac, create and install
the GitHub App for the org (or provide a token), register the `uvm-builder` runner once.

## Decision log

| # | Decision | Why |
|---|---|---|
| D1 | VMs on Virtualization.framework, container-like UX | No macOS container isolation exists; `container` is Linux-only |
| D2 | Host minimum macOS 26; macOS 27 for layered images and IPSW installs | ASIF + vmnet in 26; DiskImageKit and guest provisioning in 27 |
| D3 | Swift for CLI, daemon and agent; Go only for the scale-set listener | Native framework access; reuse GitHub's official client |
| D4 | Own OCI artifact format, Tart import on pull | Clean, documented format; reuse existing base images |
| D5 | 256 MiB lz4 chunks, zero chunks omitted | Dedup across tags, fast decompress with system Compression |
| D6 | APFS clonefile on 26, DiskImageKit overlays on 27 | Instant clones on both |
| D7 | Guest agent over vsock | Works without network or SSH, needed for runner bootstrap |
| D8 | Scale sets + JIT configs, max capacity 2 per host | Supported autoscaling protocol; licence and framework limit |
| D9 | Warm pool of never-used VMs instead of restoring saved state | Hides boot time without sharing state between runs |
| D10 | Image builds on Pedro's host via a self-hosted builder runner | Hosted runners cannot boot macOS guests |

## Open items

- Test whether a fresh `VZMacMachineIdentifier` per clone is safe.
- Measure DiskImageKit overlay vs clonefile I/O for Xcode builds.
- Unattended setup for macOS 26 guests (keyboard automation) if Pedro needs 26 guests built from IPSW.
- Redistribution of macOS images: Apple's licence does not clearly cover publishing macOS disk images. Tart's
  publisher did so publicly for years, but this is Pedro's call; images can be kept as private GHCR packages instead.
