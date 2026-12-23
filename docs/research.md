# Research: isolated macOS environments on Apple Silicon

Status: findings as of December 2026. Each section ends with what it means for macos-uvm.

## 1. Can this be a container instead of a VM?

**Apple `container` and Containerization.** Apple's open-source `container` tool (Apache-2.0, 1.0 at WWDC26) and the
`containerization` Swift package run each OCI container in its own lightweight Linux VM on Virtualization.framework.
WWDC26 added "container machines": persistent full-system Linux VMs built from OCI images that ship an init system.
Every guest is Linux. Nothing in the project runs a macOS userland.

**Kernel-sharing "macOS containers".** The macOScontainers / darwin-containers projects fork `dockerd`, `containerd`,
`runc` and `buildkitd` to run Darwin images natively. They are implemented with `chroot`, need SIP disabled, show host
processes inside the container, allow chroot escapes, and ship 7+ GB base images that cannot host Xcode cleanly.
XNU has no namespaces or cgroups, so there is no kernel primitive to build real isolation on.

**Private APIs.** Hypervisor.framework can run arbitrary guests, but a macOS guest needs Apple's virtual platform
(AVP boot ROM, auxiliary storage, hardware model, the restore flow in `VZMacOSInstaller`), which is only exposed through
Virtualization.framework. The two-VM limit is enforced by the framework and the kernel side of AVP, and it is also a
licence term, so working around it is not an option we should design for.

**Meaning for us:** macOS guests must be full VMs on Virtualization.framework. We deliver the container *experience*
(manifest, layers, registry, `run --rm`, `exec`, volumes, ports) on top of VMs.

## 2. Virtualization.framework capabilities by host version

| Capability | Since | Notes |
|---|---|---|
| macOS guests from IPSW (`VZMacOSRestoreImage`, `VZMacOSInstaller`) | 12 | Hardware model + machine identifier + auxiliary storage per VM |
| virtio-fs shared directories, virtio-vsock, NAT and bridged networking | 12-13 | Shared dirs automount in guest at `/Volumes/My Shared Files` |
| Save / restore machine state | 14 | State size follows guest RAM (about 1.2 GB for 1.2 GB used); host-bound; seconds to restore |
| Nested virtualization | 15 (M3+) | **Linux guests only** (`VZGenericPlatformConfiguration`). Apple DTS: not supported for macOS guests, by design |
| ASIF sparse disk images (`VZDiskImageStorageDeviceAttachment`) | 26 | Smaller footprint, faster transfer |
| vmnet custom topologies (`VZVmnetNetworkDeviceAttachment`) | 26 | Per-VM isolated NAT networks, custom DHCP, TCP/UDP port forwarding, shareable across processes over XPC |
| **DiskImageKit** layered disks | 27 | Read-only base (raw or ASIF) shared by many VMs, ASIF cache layer for slow storage, ASIF copy-on-write overlays. Shallow stacks perform better. Aux storage must still be copied per clone |
| **Guest provisioning** (`VZMacGuestProvisioningOptions`) | 27 host + 27 guest | Creates the first user at first boot: full name, username, password, auto-login, SSH. Ignored once a user exists |
| USB passthrough (AccessoryAccess) | 27 | User approves each device from a menu extra; not useful headless |
| Custom virtio devices | 27 | Linux guests only (needs a guest driver) |

**Concurrency limit.** The macOS 27 licence still allows "up to two (2) additional copies or instances" in virtual
environments per Apple-branded computer, for development, testing, macOS Server or personal non-commercial use, unless
Apple grants otherwise in writing. Virtualization.framework refuses to start a third macOS guest.

**Meaning for us:** keep the core working on older hosts (clones and the agent need nothing new), use ASIF and vmnet on macOS 26, and light up layered images and unattended
installs on macOS 27. Plan every scheduler around two VM slots per host.

## 3. Existing tools

| Tool | Licence / status | What it does well | Gaps for us |
|---|---|---|---|
| **Tart** (now `openai/tart`) | FSL-1.1-ALv2. Cirrus Labs joined OpenAI in April 2026; the tools continue with no dedicated team | OCI push/pull (config + 512 MiB lz4 disk chunks + NVRAM; now also stacked ASIF overlays), Packer plugin, `tart exec` guest agent, large catalogue of base images on GHCR | Fair-source licence, uncertain maintenance, Packer needed for builds, runner orchestration lives in separate products (Orchard, Cirrus Runners, now closed to new customers) |
| **Orchard** | Same as Tart | Cluster scheduler for Tart VMs | Same |
| **Lume** (trycua) | MIT | CLI + HTTP API, unattended Setup Assistant via VNC + OCR, OCI pull from GHCR | Built for AI-agent sandboxes, not CI; OCR setup is brittle |
| **geranos** (macvmio) | Apache-2.0 | OCI transfer with sparse files, zero-skipping, APFS clones, local hash checks | Transport only |
| **Anka** (Veertu) | Commercial | Mature CI product: registry, controller, GitHub runners | Paid, proprietary registry format |
| **Orka** (MacStadium) | Commercial | Kubernetes-style orchestration of macOS VMs, OCI images | Paid, tied to MacStadium hardware |
| **UTM / VirtualBuddy** | Apache-2.0 / BSD | Good desktop GUIs over Virtualization.framework | No manifest, registry or runner story |

**Meaning for us:** nobody offers manifest builds + registry + ephemeral runners under a permissive licence that is
actively maintained. Tart's on-registry format is the de-facto standard, so we read it on pull for compatibility
(existing base images), and keep our own format for what we push.

## 4. OCI registries as VM image storage

- OCI image manifests can carry non-container content: set `artifactType`, a custom config media type and custom
  layer media types. GHCR, Docker Hub, ECR, Harbor and zot accept these.
- Per-blob size limits (GHCR about 10 GB per layer) and resumable uploads mean the disk must be split. Fixed-offset
  chunks with a per-chunk uncompressed digest give cheap dedup between tags: a rebuilt image only uploads chunks that
  changed, and a pull only downloads chunks the local cache lacks.
- All-zero regions should never travel. Tart already punches holes for zero chunks on pull; we go further and omit
  them from the manifest.
- Compression: Apple's Compression framework offers lz4, zlib, lzma and lzfse, with no zstd. lz4 is fast enough to
  keep up with disk writes; zstd would need a bundled libzstd. Start with lz4.
- Public GHCR packages cost nothing to store or pull, which suits a public repository.

## 5. GitHub Actions runners

- **JIT config.** `POST /orgs/{org}/actions/runners/generate-jitconfig` (or the repo variant) with `name`,
  `runner_group_id`, `labels` returns `encoded_jit_config`; `run.sh --jitconfig <blob>` starts a single-use runner with
  no `config.sh` step and no long-lived registration token. Org scope needs the "Self-hosted runners" write permission
  (GitHub App or fine-grained token).
- **Runner scale sets.** `actions/scaleset` is GitHub's official Go client (MIT, public preview) for the scale-set
  protocol extracted from Actions Runner Controller: create a scale set (its name is the `runs-on` label), long-poll for
  messages, read `statistics.TotalAssignedJobs`, and create runners on demand with `GenerateJitRunnerConfig`. This is
  the supported way to autoscale without Kubernetes, and it reports max capacity to GitHub, which maps cleanly onto our
  two-slot limit.
- **Updates.** Ephemeral runners started with updates disabled must be on a current runner release; old runners stop
  receiving jobs. Images therefore need a scheduled rebuild that picks up new `actions/runner` releases.
- **GitHub-hosted macOS runners cannot boot VMs.** Their arm64 machines expose no hypervisor (`kern.hv_support` is
  missing and GitHub says it cannot change this), and macOS guests cannot nest anyway. Hosted runners can compile and
  unit-test our tool, never boot a macOS guest.
- **Billing.** Self-hosted runners on public repositories are free. GitHub announced a per-minute platform fee for
  self-hosted runners on private repositories in December 2025 and then postponed it; check before relying on private
  repos.
- **Security.** Self-hosted runners on a public repository will run code from fork pull requests unless the
  repository requires approval. Ephemeral VMs limit the blast radius, but runner groups should be restricted to chosen
  repositories, fork PRs should need approval, and VMs should not reach the host's LAN.

## 6. Building images reproducibly

- **Inputs we can pin:** IPSW URL + SHA-256 + build number, base image digest, hardware profile, every provisioning
  script, tool versions (Xcode, runner) by checksum.
- **What will never be bit-identical:** macOS install generates per-install identifiers, keychains, caches and
  timestamps. Bit-for-bit reproducibility is out of reach; we aim for pinned inputs, a lock file and content-addressed
  outputs, so the same digest always boots the same bytes.
- **Unattended first boot:** macOS 27 guests on macOS 27 hosts use `VZMacGuestProvisioningOptions`. Older guests need
  either keyboard automation of Setup Assistant (Packer `boot_command` style, fragile across OS releases) or starting
  from an existing base image (Tart community images).
- **In-guest settings for CI:** auto-login, SSH, disable sleep and screen saver, disable Spotlight indexing and
  software update, accept Xcode licence, `DevToolsSecurity -enable`. SIP can only be changed from recoveryOS, which a
  VM can boot into, but leave it on unless a step needs it.
- **Boot time:** a cold macOS boot takes about 20-30 s. Restoring saved state takes about 1.5-3.5 s for 1.2-1.3 GB
  of state once tuned, but saved states are tied to one host, one OS build and the exact configuration (including the
  MAC). [fast-start.md](fast-start.md) shows how per-host snapshots with fixed-MAC slots get runs and builds down to
  seconds anyway.

## Sources

- Apple, WWDC26 session 224 "Expand the capabilities of your Virtualization app": https://developer.apple.com/videos/play/wwdc2026/224/
- Apple forums, new Virtualization features in macOS Tahoe: https://developer.apple.com/forums/thread/787491
- Apple forums, nested virtualization for macOS guests: https://developer.apple.com/forums/thread/827663
- Apple forums, macOS 27 licence and VM count: https://developer.apple.com/forums/thread/845455
- Apple forums, save/restore timing: https://developer.apple.com/forums/thread/828750
- The Register on Apple container machines: https://www.theregister.com/devops/2026/06/11/apple-gives-mac-devs-a-wsl-ish-thing-to-call-their-own/5254153
- Eclectic Light on macOS 27 virtualization: https://eclecticlight.co/2026/06/12/macos-virtualisation-is-leaping-forward-in-golden-gate/
- Bitrise on WWDC26 virtualization: https://bitrise.io/blog/post/wwdc26-the-virtualization-framework-updates-that-matter-for-large-mac-fleets
- MacStadium on Cirrus Labs joining OpenAI: https://macstadium.com/blog/cirrus-labs-is-joining-openai
- Tart source (OCI manifest and disk layout): https://github.com/openai/tart
- Lume comparison: https://cua.ai/docs/lume/guide/getting-started/comparison
- geranos: https://pkg.go.dev/github.com/macvmio/geranos@v0.7.1
- Earthly on native macOS containers: https://earthly.dev/blog/macOS-native-containers
- GitHub REST, self-hosted runners and JIT config: https://docs.github.com/en/rest/actions/self-hosted-runners
- actions/scaleset: https://github.com/actions/scaleset
- runner-images issue on hvf on arm64: https://github.com/actions/runner-images/issues/9460
- GitHub Actions pricing update: https://github.blog/changelog/2025-12-16-coming-soon-simpler-pricing-and-a-better-experience-for-github-actions/
