# Merge report: `unify-targets`

Written on 2 January 2027 for the owner, to read before merging the branch into `master`.

## 1. What the branch does

Intel and Apple silicon share their guest, their virtio devices and the code under them. "No duplicated code" is
**not** reached (section 5). By a detector that looks for runs of 8 identical lines, repeated code lines fell from
7,168 to 1,331, most of them repeats within one file or in numbered experiment scripts.

| Now shared | Where |
|---|---|
| The guest's first process, agent and `hostfs`; the pinned old copy and its 18 patches are gone | `vmm/guest`, `vmm/hostbase` |
| Virtqueues, one transport for each target beside them | `vmm/hv/src/lib/virtio_ring.c`, `virtio.c`, `../modern/virtio_modern.c` |
| The virtio disk, with its block files | `vmm/hv/src/lib/pci_virtio_block.c`, `block_if.c` |
| The virtio network card, for tap, `unixgram` and `vmnet` | `vmm/hv/src/lib/pci_virtio_net.c`, `pci_virtio_net_vmnet.c` |
| The vsock device and its tests; the device tests' queue driver | `vmm/hv/src/lib/pci_virtio_sock.c`, `vmm/hv/tests` |
| What `uvm-start` promises `uvm` | `vmm/tools/uvm-start-contract.h` |
| The control socket server of the four backends, and the image builders' common steps | `Sources/UVMCore` |
| SHA-256 | `vmm/guest/sha256.h`, `arm64-boot-test/src/sha.h` |

Apple silicon's PCI host and devices moved from `arm64-boot-test/pci` to `vmm/hv/src/modern`, their tests to
`vmm/hv/tests/modern`. What each target does differently in a shared device is in its `xhyve/uvm_target.h`: threads,
queue sizes, features.

## 2. Before merging

### To do

1. **Run `apple-silicon-parts.yml` and name its result in `arm64-boot-test/linux/parts`.** The Linux build of Apple
   silicon's programs can't make `arm64e` and takes a prebuilt `uvm-init`, kept under a checksum of its sources. The
   sources changed, so without this the Linux build of the release fails. The workflow runs only on a push to
   `claude/apple-silicon-boot-wmwqgu`.
2. **Run the CI jobs that boot Intel VMs, macOS ones above all.** Only Linux was booted on the Intel VMM here (below),
   and no Intel macOS.

### Behaviour that changed

Both targets' guest:

- Apple silicon's guest is now the newer one of `vmm/`.
- The guest's DNS opens its listener anew if `accept` keeps failing.
- The guest understands `mount` and `libraries` in a layer's `uvm-layer.json`.
- `hostfs` leaves out files that their mode allows to read but that don't open, and has two new list lines,
  `protected folders` and `system none`, which only Apple silicon uses.

Disk:

- Apple silicon's disks now offer discard, and their files are locked: a second VM can't open a disk that one writes.
- The serial number of Apple silicon's disks is `BHYVE-…`, as on Intel, no longer `uvm-N`.
- Intel reports the bytes that a read wrote, not 1.
- A new `writes=` file has its last bytes written early, as a new disk copy does.
- `UVM_DISK_AT_ONCE=BYTES` is now `UVM_VMM_READ_NOW=KB`.

Network:

- Intel holds a frame until the guest has room for it; it dropped it before.
- A virtio 1.0 driver gets the 12-byte header on Intel too.
- `vmnet` is now a backend of the same card. Its interfaces are stopped at exit for the e1000 card too.

Apple silicon's vsock serves a new connection first, as Intel's did. Its disks are made with one reader
(`HOSTFS_WALKERS=1`); 32 took about a second longer there.

### Checked

- Twelve suites passed: Swift on macOS and Linux, the runner, the Intel VMM's build and device tests, Apple silicon's
  build, app, device and unit tests (thread sanitizer included), the fuzz corpus, the repository check and the Python
  tests. The Intel VMM's Linux KVM build compiles, and `reuse lint` is clean.
- Left out under x86 emulation, on `master` too: the `chips` and `insn` tests and the Intel VMM's thread sanitizer.
- **Intel VMM, booted:** its engine for ARM hosts runs it on Apple silicon. A Linux guest passed the same checks as
  with `master` (disk with `writes=`, AHCI, vsock, shared folders, published ports, network through gvproxy): 34
  passed. `net-github` and `net-runner` fail, on `master` too.
- **Apple silicon:** `recovery:arm64` VMs behaved as with `master`: run, exec, cp, stop, start, restart, kept writes,
  and a network with DHCP, downloads and an upload.
- `uvm run --rm`, 60 starts of each in turns: median 291 ms, 290 ms with `master`.
- uvm Preview opened Terminal and Disk Utility as quickly as `master`'s: three cold starts of Terminal in turns had
  medians of 14.04 s and 14.05 s.
- The VMM's own test kernel (`vmm/kvm/testkernel`) on the Intel VMM: the same results as with `master`.

### Not checked

- Intel macOS guests, and VT-x: the engine used here replaces the processor, so `vmx.c` never ran.
- `vmnet` on a real Mac. Its test runs against a fake `vmnet` on Linux.
- All of macOS, and macOS 11, in uvm Preview.
- The Virtualization.framework and QEMU backends, whose control socket and build code changed.
- The Linux-based build of Apple silicon's parts, and the workflows.
- An installable package: `scripts/package.sh` fails on this Mac (macOS 26.7.2, Xcode 27.3) on `master` too, first at
  `lipo -verify_arch` with two architectures, and with that worked around, at the same signature errors.

## 3. Faults found in review, not fixed

Found by reading the code. **None was reproduced.** The branch fixes none of them.

### Checked a second time

| # | Fault | What can happen | Where |
|---|---|---|---|
| 1 | A fork PR's build output can reach a release job | Someone else's programs are installed with `sudo` in a job that can publish packages. The published Mac PKG is built separately. | `packaging/linux/swift-parts.py:56-58`, `.github/workflows/release.yml` |
| 2 | The Intel VMM's AHCI reads a command's type again from guest memory when it completes | A guest can crash the VMM or have host stack bytes used as disk ranges. | completion callback in `vmm/hv/src/lib/pci_ahci.c` |
| 3 | `secure: true` can't make a new base | The build always fails, as a file it needs is never written. | `Sources/uvm/RecoveryBase.swift`, `vmm/ci/get-basesystem.sh:10`, `vmm/ci/mkbase.sh:30` |
| 4 | A rebuild keeps the old guest agent | After an upgrade of `uvm` a rebuild is a cache hit. A new macOS is ignored too with `ipsw:latest`. | `Sources/UVMVirtualization/Builder.swift:157-166` |
| 5 | A compromised Preview guest can command the host's app | It can write files into folders of the user, or end the VM. | `arm64-boot-test/window/host.m:1049`, `apps.h:366` |
| 6 | `password: {secret: X}` becomes the password itself | The administrator has a password that can be guessed. | `Sources/UVMCore/Manifest.swift:247` |
| 7 | Apple silicon's `-arm64` images are saved under another name | `run` doesn't find them and pulls again; without a network it fails. | `Sources/uvm/ImageCommands.swift:14` |

**Fix 1 first.** It is on `master` now and needs only a pull request from outside.

### Reported by the review agents, not checked again

Treat these as leads.

**CLI and agent**

- Stopping an Intel VM while it boots can leave it running, and `rm` can then delete its disk.
- `uvm stop -t 300` powers off after 60 s on Apple silicon (the fixed 60 s was confirmed, `VMRunner.swift:225`).
- With no vsock the agent listens on TCP on every address, without authentication (QEMU).
- `env` secrets in a manifest are turned into text, like the password.
- `ghcr.io/a/b:c` and `ghcr.io/a_b:c` share a folder in the local store.
- `uvm prune --build-cache` leaves the recovery builds' cache.
- A command that doesn't exist exits with 1 and not 127.
- A registry whose name only starts with `localhost` or `127.0.0.1` gets plain HTTP, credentials included.

**Intel VMM and guest**

- The emulated e1000 can loop forever or end the VMM on bad guest values, and doesn't check DMA addresses.
- AHCI takes addresses that aren't mapped; with `writes=` this can crash.
- A writable shared folder lets the guest change any extended attribute, quarantine included.
- The `-g` debug port listens on every interface.
- With a root-owned install, `sudo` runs a cached copy of the base scripts that the user can change.
- `mkrecovery.sh` uses fixed `/tmp` paths under `sudo`.
- A bad Apple signature stops `get-basesystem.sh` only with `SECURE=1`.
- `get-basesystem.sh` turns Spotlight off on all volumes and doesn't turn it on again.
- `get-basesystem.sh`'s download fails if `OSXKVM` isn't set.
- The PKG puts `direct-boot.sh` where it doesn't find its neighbors, and leaves out `vmm/tools`.
- `direct-boot.sh --stop` stops every VM that uses the same VMM.
- Suspected: a program without rights in the guest may reach the root agent over vsock loopback.

**uvm Preview**

- The guest's first app name isn't checked and can lead out of the cache folder.
- The guest can read the Mac's clipboard while the VM's app is in front.
- `/tmp/uvm-boot-test` is shared between the users of a Mac.
- A malformed window list ends the VM.
- A release isn't held back by Apple silicon's tests.
- `app/sign.sh` doesn't sign `Helpers/uvm-windows`.
- `uvm-start --stop` signals whatever process has the number in the PID file.
- Suspected: downloaded parts aren't all checked against a digest.
- Suspected: the network filter doesn't keep the guest from a local network with public addresses.

**Runner, CI and releases**

- A self-hosted runner, if one is registered, can be used by a fork's pull request.
- Two runner hosts with the same name delete each other's runners.
- Releases deadlock once all earlier PKG artifacts have expired.
- `release.yml` gives `contents: write` to jobs that don't need it, and `master` has no branch protection.
- `mac-turn.yml` and `session-watch.yml` run a script from another branch with `actions: write`.
- A live session runs newly pushed scripts while its runner token is on disk.
- `install-qemu.sh` installs a package as root without a checksum.
- A job that starts and ends between two polls counts as a failure.
- The PKG has no trusted signature and isn't notarized.

## 4. Stale documents

- `docs/design.md` still says that Intel hosts are not a goal.
- `docs/spec/agent-protocol.md` is reported to have the message layout reversed, among other errors. Not checked.

## 5. Still duplicated or side by side

| What | Why it was left |
|---|---|
| Disk builders: `base.m` (Apple silicon), `mkbase.sh` with `base-spec.sh` (Intel) | They make different systems. A rewrite that needs Intel macOS to try |
| Apple downloads in the CLI, uvm Preview and the Intel guests' tools | Apple serves each set of releases by another protocol |
| Three tables of releases | They list different releases; one format would take new generators and readers |
| The PCI host: `pci_emul.c` (Intel), `modern/pci.c` (Apple silicon) | Different hardware: legacy x86 and ECAM |
| The two virtio transports, `virtio.c` and `virtio_modern.c` | Different versions of virtio; macOS on Intel needs the old one |
| Two programs called `uvm-start` (C for Intel, Objective-C for Apple silicon) | They share the contract; what they do to start a VM differs |
| The rest of `arm64-boot-test/` beside `vmm/` | Apple silicon's loader, app and research tools; moving them removes no duplication |
| Numbered experiment scripts, many of them alike | Kept as research history; deleting them is the owner's choice |

Also as before: Apple silicon's VMM supports neither `-v` nor `-p`.

## 6. A build trap

On macOS `make -C vmm/hv` rewrites the tracked `vmm/hv/src/include/xhyve/dtrace.h`. Restore it before committing, or
`vmm/ci/check.sh` fails with undefined `dtrace` symbols.
