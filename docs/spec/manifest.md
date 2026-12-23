# Image manifest (`uvm.yaml`)

The VM tool owns this format; this page describes it and marks proposed extensions. Unknown keys should be an error,
so a typo never silently changes a build.

## Core fields

```yaml
name: ghcr.io/0rg4n1z4t10n/macos-uvm/runner     # repository to push to
tags: ["27.2"]                                   # optional

from:                                            # exactly one of image / ipsw
  image: ghcr.io/0rg4n1z4t10n/macos-uvm/base:27.2@sha256:…   # pin by digest for reproducible builds
  # image: ghcr.io/cirruslabs/macos-sequoia-base:latest     # Tart image, pulled read-only (experimental)
  # ipsw:
  #   url: https://updates.cdn-apple.com/…/UniversalMac_27.2_…_Restore.ipsw
  #   sha256: "…"                                # macOS 27 host + guest for unattended setup

hardware:
  cpus: 4
  memory: 8GiB
  disk: 100GiB                                   # may grow a parent's disk, never shrink it

provision:                                       # run in the booted guest through uvm-agent, as root, in order
  - run: |
      systemsetup -setcomputersleep Never
      mdutil -a -i off
  - script: ../runner/guest/install-runner.sh    # relative to this file; copied in, then run
    env: { RUNNER_VERSION: "2.330.0" }
  - copy: { src: files/runner.plist, dst: /Library/LaunchDaemons/dev.runner.plist }
```

Every image also gets the `uvm-agent` LaunchDaemon, an `admin` user with passwordless sudo, and SSH on.

## Semantics

- A non-zero exit fails the build and deletes the VM (proposed `--keep-on-failure` keeps it for inspection).
- After the last step the guest is shut down through the agent, and the build waits for the VM to stop before it
  layerizes the disk, so the image is consistent.
- Secrets never go in the manifest. Proposed: `env: { TOKEN: { secret: NAME } }`, read from the builder's environment
  or keychain and never written to the image config or logs.

## Proposed extensions

| Field | Purpose |
|---|---|
| `labels:` | Extra OCI manifest annotations (`org.opencontainers.image.description`, …) |
| `user:` | First user for IPSW installs on macOS 27 (`VZMacGuestProvisioningOptions`): name, full name, password secret, auto-login, SSH |
| `runtime:` | Defaults for `uvm run`: user, working directory, command |
| `- reboot: true` | Reboot and wait for the agent to come back |
| `timeout:` per step | Fail a hung step |

## Proposed lock file (`uvm.lock`)

`uvm build` would write it next to the manifest, and later builds would use exactly those inputs until
`uvm build --update`:

```yaml
lockVersion: 1
from:
  image: { ref: "ghcr.io/…/base:27.2", digest: "sha256:…" }
  # or ipsw: { url: "…", sha256: "…", version: "27.2", build: "27C52" }
steps:
  - { index: 0, digest: "sha256:…" }   # digest of the step definition plus any file it references
uvm: "0.0.1"
```

With step digests, an unchanged prefix of steps on the same `from` digest could reuse a cached intermediate image,
the way Docker reuses layers. On macOS 27 hosts each cached prefix can be stored as an ASIF overlay.

## Reproducibility

Pinned inputs (`from` by digest or IPSW by SHA-256, scripts in the repository, tool versions in `env`) plus the lock
file make builds repeatable. macOS installs are never bit-identical (per-install identifiers, caches, timestamps), so
the guarantee is "same inputs in, content-addressed image out", and the image config records the manifest and lock
digests so any image can be traced back to them.
