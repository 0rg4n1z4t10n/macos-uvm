# The GitHub runner as a layer on macOS Recovery

Pedro's idea (2026-12-23): boot macOS Recovery as the runner VM and start a
GitHub Actions runner from it. Recovery stays as it is; everything the runner
needs is on a second disk, the layer, that the VM mounts at `/Volumes/<name>`.

Status: the layer is built and the VM mounts it; the runner's programs are
being made to start in Recovery. A real job needs a registration credential
(see the end).

## What's here

| File | What it does |
| --- | --- |
| `layer.sh DIR` | Puts the layer in DIR: the actions runner (checksum checked), git, gzip, du, zip, a `shasum` that uses Node, a `sudo` stand-in, GitHub's addresses, and the start scripts. |
| `mkdisk.sh SRC OUT NAME SIZE` | Makes the layer disk (raw GPT, HFS+ journaled) for uvm-vmm. |
| `guest/runner-env.sh` | The runner's environment: runs as root (`RUNNER_ALLOW_RUNASROOT`), home, temporary files and work folder on the layer disk. |
| `guest/run-job.sh [FILE]` | Runs one job from a one-time (JIT) runner config, deleting the config before the runner starts. |
| `guest/uvm-run.sh` | Started by Recovery's uvm init from each data volume: finds a runner config given to the VM (`/Volumes/uvm-runner/jitconfig`, the virtio-fs share, or the layer itself), runs the job; init then powers the VM off. Without a config it does nothing. |
| `guest/net-dns.sh` | Gives the VM a DNS server (Recovery gets none from DHCP in uvm-vmm) and GitHub's addresses in `/etc/hosts`, until name lookups are fixed in the base. |
| `ci/live.sh`, `live/NNN.sh` | The live session that runs these experiments on a `macos-15-intel` runner (workflow `runner-recovery.yml`). |

## Findings (Recovery 15.8.3, 24H241, uvm-vmm on macos-15-intel)

What the runner needs against what Recovery has:

- **Libraries:** nothing missing. The runner's 17 Mach-O files need 176 system
  libraries, Node 24 needs 164 and git 165; all are in Recovery's shared cache
  (681 libraries).
- **Tools Recovery lacks:** git, gzip, xz, zstd, shasum (its Perl lacks
  `Fcntl`, `Socket` and other modules), du, rsync, python3, sudo, zip. It has
  bash 3.2, sh, curl, tar, unzip, jq, perl, ssh, codesign, hdiutil.
- **Users:** none to speak of; the runner runs as root.
- **Certificates:** the system root keychain and `/etc/ssl/cert.pem` are there;
  `trustd` runs. curl gets HTTP 200 from github.com over TLS.
- **Clock:** the guest's clock matches the host's (within 2 s).
- **Network:** en0 gets an address from vmnet within a second and reaches
  GitHub by address; no DNS server is configured, so names don't resolve.
- **Disk:** diskarbitrationd mounts the layer disk 105 s after the shell is
  ready. Mounting it ourselves early would save most of that.
- **launchd services:** configd, opendirectoryd, securityd, notifyd, trustd and
  mDNSResponder all run.

In the booted VM:

- **Node 24** runs (`v24.24.0 x64`, also `--jitless`). In a chroot on the host
  it is killed with signal 9: Node is signed with a Developer ID and the
  hardened runtime, and macOS has amfid check such signatures by path, which
  from a chroot points to a file the host doesn't have. Not a Recovery problem.
- **The runner (.NET)** is refused: Recovery enforces library validation, and
  `Runner.Listener` and its .NET libraries have different Team IDs. `layer.sh`
  now signs all of them ad hoc on the host (not yet tried in the VM).
- **git** from the Command Line Tools runs.

Still open: the ad hoc signatures in a VM, DNS through `net-dns.sh`, a full
job-like script (live 012-013 are ready), and the slow mount of the layer.

## Into uvm-runner

uvm-runner gives each VM its one-time config through `uvm run -v
DIR:uvm-runner:ro`. uvm-vmm has no virtio-fs yet, so for this backend the VM
tool would turn that into a small read-only disk named `uvm-runner`, which
`guest/uvm-run.sh` already looks for. The layer is a second disk of the image.
Nothing else in uvm-runner changes.

## Open for Pedro

- A real job needs a way to register a runner. Neither this project's sessions
  nor a workflow's own token can. The smallest option is an Actions secret on
  macos-uvm holding a fine-grained token limited to that repository with
  "Administration: Read and write"; the workflow would use it on the host only,
  to ask for a single-use runner config, and only that config enters the VM.
- git, gzip, du and zip come from the CI Mac's own copies, which is fine for
  experiments but can't be published. A layer we ship needs open-source builds
  of them.
