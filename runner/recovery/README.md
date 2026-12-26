# The GitHub runner as a layer on macOS Recovery

The owner's idea (2026-12-23): boot macOS Recovery as the runner VM and start a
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

## Open for the owner

- A real job needs a way to register a runner. Neither this project's sessions
  nor a workflow's own token can. The smallest option is an Actions secret on
  macos-uvm holding a fine-grained token limited to that repository with
  "Administration: Read and write"; the workflow would use it on the host only,
  to ask for a single-use runner config, and only that config enters the VM.
- git, gzip, du and zip come from the CI Mac's own copies, which is fine for
  experiments but can't be published. A layer we ship needs open-source builds
  of them.

## Live 019 and 020 (run 51715364543, fast-boot base at VMM 9b694a0)

- GitHub's runner and its Node run as shipped, without re-signing: with amfid's job kept (019) and with
  `amfi_get_out_of_my_way=1` and no launchd (020). The ad hoc copy is gone from the layer.
- A job's steps work without any of Apple's services: the repository tarball over the REST API, a git clone,
  a Node action with inputs and `GITHUB_OUTPUT`, bash steps with sha256sum and gzip. Node's first start 1 to 3 s,
  then instant.
- The runner's own connection to GitHub fails: "The SSL connection could not be established". .NET checks
  certificates only through Security.framework, which asks trustd.
- The switch to launchd from the test's own command didn't help: only programs that launchd starts find its
  services, and the command was started before. So the job now runs as launchd's job of the layer
  (`uvm-layer.json` → `jobs.d/com.github.uvm.runner-job.plist` → `job.sh`), and `uvm-run.sh` hands process 1 over,
  then passes the job's output and exit status back to `uvm run`. Live 022 checks it.
- A shutdown from inside ends the VM in 0 to 1 s.

The runner's normal way: boot argument `amfi_get_out_of_my_way=1`, image keeps securityd, trustd and dirhelper
(.NET reads the certificate with securityd: control channel thread's finding), the switch to launchd at the
job's start. What a job still misses there: every other Apple service (configd, opendirectoryd, cfprefsd, logd, notifyd, diskarbitrationd, mDNSResponder), so `security`,
the keychain, codesign with real identities, `defaults`, `dscl`, `hdiutil` and `diskutil` don't work; the
layer's jobs file adds any of them that a job needs.

## What the runner itself calls on macOS (2.339.1, from its libraries; read on Linux, not traced)

| Call | Where | Service behind it | In the VM |
|---|---|---|---|
| TLS to GitHub (broker, pipelines, results): SecureTransport and `SecTrustEvaluate` | System.Net.Security, libSystem.Security.Cryptography.Native.Apple | trustd (which needs dirhelper); trustd also fetches OCSP and intermediate certificates over the network | kept, with securityd, which .NET needs to read the certificate |
| the runner's RSA key (`.credentials_rsaparams`), signing its token requests: `SecKeyCreateWithData` | System.Security.Cryptography | none, in the process | works |
| system proxy settings: `CFNetworkCopySystemProxySettings`, `CFNetworkCopyProxiesForURL` | System.Net.Http | configd | not kept: the call finds no configd and means no proxy |
| proxy authentication: GSS (Kerberos, NTLM) | System.Net.Security | GSS, Heimdal | only with an authenticating proxy |
| names: `getaddrinfo` | libSystem.Native | mDNSResponder's socket | our `dns` service answers it |
| ICU for text | libSystem.Globalization.Native | none | works (`--version`, `--help`) |
| keychain (`SecKeychain`) | Azure.Core, MSAL | securityd | only for Azure sign-in in jobs, not by the runner |

The runner writes `.runner`, `.credentials`, `_diag` and `_work` inside its own folder, so that folder has to be
writable.

## The product path: an image uvm builds, uvm-runner, the uvm command line

- `examples/runner-recovery/uvm.yaml`: `from: recovery`, its layer named `actions-runner` with the runner, our
  scripts and `jobs.d/com.github.uvm.runner-job.plist` as the layer's service. `layer.sh` runs in the build VM
  (`GIT=none`): it checks the runner's SHA-256 with `uvm-init sha256` (Recovery has no openssl) and stops when nothing can check it, and the CI session checks every file of the layer against the release on the Mac, takes nothing of Apple's, so the pushed layer passes
  the push policy. Without git, actions/checkout downloads the repository over the REST API (019: works).
- `runner/examples/recovery.json`: a uvm-runner pool on that image with
  `"command": ["/Volumes/actions-runner/uvm-run.sh"]`; uvm-runner gives each VM its one-time config as
  `-v DIR:uvm-runner:ro`, which `uvm-run.sh` finds at `/Volumes/uvm-runner/jitconfig`.

What this path still needs from uvm and its base, none of it tried yet:
1. `amfi_get_out_of_my_way=1` for runner VMs: uvm takes boot arguments only from `BOOT_ARGS` today; kcboot's
   default (guest-init 32e8f91) or a manifest or `uvm run` field would do.
2. Fewer of Apple's jobs: uvm's base keeps launchd's job list as Apple made it, so the switch starts all of
   Recovery's jobs (about 12 s, vmm/guest/README.md) where the runner needs three. The "runner" recipe of
   vmm/recovery/service-layer.py, made on each Mac and never pushed, is the way; uvm would need to make and
   attach it.
3. A writable runner folder: the runner writes `.runner`, `.credentials`, `_diag` and `_work` into its own folder.
   If uvm gives a VM the layer read-only, `run-job.sh` copies the runner (about 290 MB) to /private/var/tmp, which is
   on the RAM Data volume. A clone of the layer's disk for each VM avoids that.
4. uvm-runner's `command` field (`Command` in config.Pool, passed as `uvm run ... IMAGE -- CMD`) is on
   claude/project-thread-b2nk1c, not on master yet.

## The real job (024, run 51829880629, 25 December)

A one-time runner registered for macos-uvm took uvm-probe.yml's job (run 51830546588) inside our VM on macOS 15.8.3
(24H241), booted with `amfi_get_out_of_my_way=1`: checkout, setup-node 22, github-script reaching the API, bash
steps. Job asked for 18:38:47Z, runner listening 18:39:12Z, job done 18:41:04Z; no runner left afterwards.

Found there: setup-node's "Adding to the cache" took 49 s. The tool cache sits in `_work` on the layer disk (HFS+ on
the emulated AHCI controller, in a nested VM) and Node is a few thousand small files. To measure in the next Mac
session: the same extraction on the layer disk, on the RAM volume and with virtio-blk; then `RUNNER_TOOL_CACHE` or the
disk model. Common tool versions can come as an optional layer on top (not in the base). The VM was named localhost;
`uvm-run.sh` now names it after its runner (from the JIT config's `.runner`).

What stands between this and Pedro's own jobs:
1. Host service (small): this branch's runner/ (command field, job-ran fix, registration fix, e2e tests) merged and
   in the PKG, then one check on a Mac with the real uvm. Planned for 0.0.9.
2. uvm (medium, uvm tool thread): boot arguments per image or run, the three-job service layer made on each Mac,
   a writable layer clone per VM.
3. Image (small to medium): examples/runner-recovery built, checked against the push policy, pushed; one real job
   through uvm-runner and uvm.
4. Apple silicon (large): arm64 fast boot with network, disks and agent, an arm64 recovery base, the osx-arm64 runner;
   only Pedro's Mac can host it.

The repository secret UVM_RUNNER_TOKEN serves only 024 and runner-token-check.yml; uvm-runner keeps its own
credential. It can go once item 3 has passed its real job, unless 024 becomes a regular test.
