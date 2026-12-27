# macos-uvm design

Status: v0, aligned with the CLI contract the VM tool and runner work agreed on 2026-12-23. Read
[research.md](research.md) for the evidence behind each decision. Where this document and the code differ, the code
wins and this document should be fixed.

## Goals

1. A macOS environment that is **isolated** (a full VM per run, nothing shared with the host or other runs) and
   **reproducible** (built from a manifest with pinned inputs, identified by an OCI digest).
2. **Registry-native:** `uvm push` / `uvm pull` against any OCI registry, GHCR by default.
3. **Interactive use like Docker:** `uvm run --rm IMAGE -- CMD`, `uvm exec`, `uvm shell`, volumes.
4. **Ephemeral GitHub Actions runners:** one fresh VM per job, registered just in time, destroyed afterwards.
5. Releases built and published only by GitHub Actions; users install a prebuilt PKG.

Non-goals for v1: Linux guests, Intel hosts (proposed as a second backend, see [hosts.md](hosts.md)), more than two macOS VMs per host, a GUI app.

## Components

```
  uvm.yaml ──uvm build──▶  image store  ◀──uvm pull──  OCI registry (GHCR)
                                │        ──uvm push──▶
                                │ APFS clonefile (all hosts) or DiskImageKit overlay (macOS 27)
                                ▼
  uvm run / exec / shell ──▶ instance (owned by the uvm process that started it, control socket in its dir)
                                │ virtio-vsock 7070            virtio-fs shares
                                ▼                               ▼
                             uvm-agent (LaunchDaemon in guest)  /Volumes/My Shared Files/<tag>
  uvm-runner (per-user LaunchAgent, Go) ── calls the uvm CLI ── GitHub: scale set / JIT config
```

| Component | Language | Runs as | Responsibility |
|---|---|---|---|
| `uvm` | Swift (SwiftPM at repo root, 5.10 language mode, Swift 6 toolchain) | the logged-in user | build, push, pull, run, exec, shell, ip, ls, images, stop, rm |
| `uvm-agent` | Swift | LaunchDaemon inside the guest | exec with stdio, file copy, readiness, over virtio-vsock port 7070 |
| `uvm-runner` | Go (`runner/`, own go.mod) | per-user LaunchAgent in an auto-logged-in session | Ephemeral runner pool; talks to the VM tool only through the `uvm` CLI |

No host daemon in v1. The process that runs a VM owns it and exposes a control socket in the instance directory, so
`uvm stop`, `uvm exec` and `uvm ls` work from other shells. Running everything in the user's session follows Apple's
guidance that macOS guests belong in a logged-in user session rather than a root daemon.

Both binaries ship in one PKG at `/usr/local/bin`.

## Paths

Everything lives in app-specific locations, per the owner's preference:

| What | Path |
|---|---|
| State root (`UVM_HOME` overrides) | `~/Library/Application Support/macos-uvm` |
| Image store, instances, logs | under the state root (must be APFS on one volume, so clones are instant) |
| Registry credentials | login keychain |
| Runner config and GitHub App key reference | under the state root (key itself in the keychain) |

## Host versions

| Host | What works |
|---|---|
| macOS 14-15 | Everything in v1 with raw disks and APFS clones: pull, push, run, exec, build from an existing image |
| macOS 26 | Adds ASIF disks and vmnet networks (per-VM isolated NAT, port forwarding) |
| macOS 27 | Adds DiskImageKit stacked images and unattended base installs from IPSW (`VZMacGuestProvisioningOptions`) |

Features check the host version at run time and fail with a clear message when unavailable.

## Fast start and fast builds

The owner's requirement: a cold boot in about 3 s from a purpose-built minimal base image; no saved-state restore, no stock
image full of UI. Detail and numbers: [boot-time.md](boot-time.md). In short:

- The best measured stock guest reaches SSH in about 11 s; VZ, AVPBooter, iBoot and the kernel take about 2-3 s; the
  rest is userland, which is what we cut.
- Two image flavours built from the same IPSW: **build** (SIP off in the guest, launchd trimmed to the services Xcode
  builds and signing need, no auto-login, agent as an early LaunchDaemon; estimate 4-7 s, ~3 s best case) and
  **desktop** (adds a minimal auto-login Aqua session for Simulator and UI tests; slower).
- Booting without Apple's boot chain and third-party kexts are not possible in VZ macOS guests. Custom kernel collections need
  a guest of macOS 14.4 or later and are unproven on macOS 26 and 27.
- Builds: Docker-like step cache; a changed step cold boots the build flavour, runs, syncs and stops.
- Every boot records a timeline (VZ start, kernel, launchd, agent hello) so the number is measured, not guessed.

## Images and clones

- **Image store:** registry blobs by digest, plus one unpacked, read-only copy of each image (disk, aux storage,
  config). Images are never booted directly.
- **Instances:** `clonefile(2)` of the image disk plus a copy of aux storage (instant, copy-on-write). On macOS 27,
  stacked images use a DiskImageKit stack instead (after v1): shared read-only base plus a per-instance ASIF overlay.
- **Per instance:** new random MAC address. The machine identifier is kept from the image (Tart does the same and runs
  two clones side by side). A fresh identifier per instance is an open item to test.
- **Limit:** `uvm` checks the two-VM limit before boot, maps Virtualization's own limit error, and exits with code 75
  and stderr starting `uvm: error: vm-limit-reached:`.

## Manifest

Image manifests are YAML files named `uvm.yaml` (`Uvmfile` also accepted). Full spec: [spec/manifest.md](spec/manifest.md). Example:

```yaml
name: ghcr.io/0rg4n1z4t10n/macos-uvm/runner
from:
  image: ghcr.io/0rg4n1z4t10n/macos-uvm/base:27.2@sha256:...
cpus: 4
memory: 8GiB
disk: 100GiB
provision:
  - run: sudo mdutil -a -i off
  - script: ../runner/guest/install-runner.sh
    env: { RUNNER_VERSION: "2.330.0" }
  - copy: { src: files/sshd_config, dst: /etc/ssh/sshd_config }
```

Steps run in the booted guest through `uvm-agent`, as root, in order. `script` paths are relative to the manifest and
are copied in before running. Every image also gets the `uvm-agent` LaunchDaemon, an `admin` user with passwordless
sudo, and SSH enabled.

Reproducibility comes from pinned inputs: `from` by digest or IPSW by SHA-256, scripts in the repository, tool
versions in step `env`. A lock file that records resolved digests is proposed in the spec. macOS installs are never
bit-identical, so the guarantee is "same inputs in, content-addressed image out".

**Base images from IPSW** need host and guest on macOS 27 (`VZMacGuestProvisioningOptions` creates the user and turns
on auto-login and SSH). For older guests, start `from:` an existing image, including Tart images pulled read-only.

## OCI format

Full spec: [spec/oci-image.md](spec/oci-image.md). Summary:

- OCI image manifest, `artifactType: application/vnd.uvm.vm.v1`.
- Config blob `application/vnd.uvm.config.v1+json`: platform, hardware model, CPU/memory defaults, disk size, OS version
  and build, chunk map (which chunk covers which offset, which are holes), provenance.
- Layers: disk chunks `application/vnd.uvm.disk.chunk.v1+lz4` (256 MiB uncompressed, fixed offsets, zero chunks
  omitted), aux storage `application/vnd.uvm.auxstorage.v1`, ASIF overlay chunks for macOS 27 come later (not in v1).
- `org.opencontainers.image.source` links the GHCR package to the repository.
- Pull is parallel and resumable, skips chunks already present locally, and writes sparse files. `uvm pull` compares the
  remote manifest digest with the local one and does nothing when they match.
- Tart images (`ghcr.io/cirruslabs/...`) can be pulled read-only, converted on the way in. Experimental.
- Optional later: cosign keyless signatures from the publishing workflow.

## Guest agent

Spec: [spec/agent-protocol.md](spec/agent-protocol.md). `uvm-agent` listens on virtio-vsock port 7070; the host
connects through `VZVirtioSocketDevice`. It works before networking is up and with networking off. `uvm run IMAGE --
CMD` and `uvm exec` use it to run commands and stream output. SSH stays available for debugging.

## Interactive use

```
uvm run --rm IMAGE -- sw_vers                           # fresh VM, run one command, exit with its status, delete
uvm run --name dev -v ~/src:/src -p 8080:80 IMAGE       # keep running until the guest powers off
uvm exec dev -- xcodebuild -version
uvm shell dev
uvm run --graphics IMAGE                                # window instead of headless
uvm stop dev && uvm rm dev
```

- `-v HOST_DIR:GUEST_DIR[:ro]` shares a directory with virtio-fs, mounted by uvm through the agent (`mount_virtiofs`) before
  the command runs. `-v HOST_DIR:TAG[:ro]` leaves it at `/Volumes/My Shared Files/TAG` (`/Volumes/TAG` on uvm-vmm).
- `-p [IP:][HOST_PORT:]GUEST_PORT` publishes a TCP port, on 127.0.0.1 unless an IP is given (docker: every interface). Something
  listens on the host (uvm-vmm itself; on Apple silicon `PortPublisher` in the process that runs the VM) and turns each connection
  into one to the agent, whose `connect` reaches the port in the guest: no network card, no address to look up. `uvm port`, and PORTS in `uvm ps`.
- `--rm` deletes the instance on every exit path. SIGINT/SIGTERM stop the guest gracefully, force after 30 s
  (`--stop-timeout`), clean up, and exit 130/143.
- Exit codes: 0 ok, 1 general, 2 usage, 3 not found, 4 name in use, 75 VM limit.
- Later: port forwarding with vmnet on macOS 26+.

## Networking and isolation

- v1: NAT per VM (`VZNATNetworkDeviceAttachment`).
- macOS 26+: one vmnet shared-mode network per VM so VMs cannot reach each other, and port forwarding.
- Recommended for public-repo runners: a host-level filter that blocks guest traffic to private ranges (RFC 1918,
  link-local) while allowing the internet.
- No host directories are shared unless `-v` asks. Clipboard, USB and Apple Account are off.

## Ephemeral GitHub runners

Detail: [runners.md](runners.md). `uvm-runner` keeps a pool of at most two single-use VMs, fetches a JIT runner config
per VM, delivers it through a read-only shared directory, and an in-image LaunchDaemon runs exactly one job and powers
the VM off. `uvm run --rm` then deletes the instance.

## CI and releases (this repository)

- The default branch is `master`. Workflows trigger on `master`; a release happens when `VERSION` changes on `master`.
  Versions start at 0.0.1.
- **Hosted macOS runners (arm64):** build the Swift package and `runner/` (Go, darwin/arm64, no cgo), run unit tests,
  run OCI push/pull tests against a local registry binary such as zot, build the PKG, and publish the GitHub Release.
  Unsigned unless the owner adds signing secrets. These runners cannot boot a VM.
- **Image pipeline (proposed):** a workflow that runs on the owner's own Mac, because macOS guests cannot nest. It runs on
  `master` pushes that touch image manifests and on a weekly schedule (new `actions/runner` releases), builds and pushes
  to `ghcr.io/0rg4n1z4t10n/macos-uvm/*`. It needs a VM slot, so it either runs inside a uvm runner VM's host session
  through a dedicated host-level runner, or the runner pool reserves a slot for it. Fork pull requests never run it.
- **E2E tests:** on the same host: pull, `uvm run --rm IMAGE -- sw_vers`, check exit codes.

One-time manual steps, because GitHub and macOS require a person: install the PKG on the host Mac, turn on auto-login
for the user that runs `uvm-runner`, create and install the GitHub App for the org (or provide a token), and register
the host-level runner for image builds.

## Decision log

| # | Decision | Why |
|---|---|---|
| D1 | VMs on Virtualization.framework with a container-like UX | No macOS container isolation exists; Apple `container` is Linux-only |
| D2 | Host minimum macOS 14; macOS 26 and 27 features detected at run time | Clones and agent work everywhere; ASIF, vmnet, DiskImageKit and provisioning are additive |
| D3 | Swift CLI and agent; Go runner service that only uses the CLI | Native framework access; clean boundary; Go fits GitHub's own runner tooling |
| D4 | No host daemon in v1; the process that runs a VM owns it | Simpler, and macOS guests belong in a user session |
| D5 | Own OCI artifact format, Tart pull for compatibility | Documented format; reuse existing base images |
| D6 | 256 MiB lz4 chunks, zero chunks omitted, per-chunk uncompressed digests | Dedup across tags, fast decompression with the system Compression framework |
| D7 | APFS clonefile everywhere, DiskImageKit overlays on macOS 27 | Instant clones |
| D8 | Guest agent over vsock port 7070 | Works without network or SSH |
| D9 | JIT runner config per VM, one job per VM, pool capped at two | Licence and framework limit; no long-lived tokens |
| D10 | Image builds on the owner's host | Hosted runners cannot boot macOS guests |
| D11 | Default branch `master` | The owner's rule |
| D12 | No saved-state restore; fast cold boot from a trimmed base image | The owner's rule; userland is where boot time goes |
| D13 | Build and desktop image flavours of a trimmed real macOS (the owner chose this option on 2026-12-23) | Builds need no GUI session; Simulator and UI tests do |
| D14 | Docker-like step cache for builds | Unchanged steps cost nothing |
| D15 | VM backend interface: `vz` (Apple Silicon) now, `hvf` (Intel, QEMU + OpenCore, guests up to macOS 26) proposed | The owner wants Intel and Apple Silicon; VZ can't boot macOS on Intel ([hosts.md](hosts.md)) |

## Open items

- Fresh `VZMacMachineIdentifier` per instance: safe or not.
- The measurements listed at the end of [boot-time.md](boot-time.md), above all the boot timeline of a trimmed guest.
- Automating `csrutil disable` in the guest's recoveryOS during image builds.
- Runner scale sets (`actions/scaleset`) instead of plain JIT registration, for demand-based scaling.
- DiskImageKit overlays versus APFS clones for Xcode-heavy I/O.
- Unattended setup for macOS 26 and older guests built from IPSW.
- Redistribution of macOS images: Apple's licence does not clearly cover publishing macOS disk images. Tart's
  publisher did so publicly for years, but this is the owner's call; images can be kept as private GHCR packages.
