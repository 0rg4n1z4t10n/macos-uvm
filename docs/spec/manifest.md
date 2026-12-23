# Uvmfile specification (uvm/v1alpha1)

A `Uvmfile` (YAML; `Uvmfile`, `Uvmfile.yaml` or `uvm.yaml`) declares one image. Unknown keys are an error, so typos
never silently change a build.

```yaml
apiVersion: uvm/v1alpha1          # required
kind: Image                       # required
name: ghcr.io/0rg4n1z4t10n/macos-uvm/runner   # repository to push to
tags: ["27.2", "latest"]          # optional, default ["latest"]

from:                             # exactly one of ipsw / image
  ipsw:
    url: https://updates.cdn-apple.com/.../UniversalMac_27.2_..._Restore.ipsw   # or "latest" (resolved and locked)
    sha256: "…"                   # required unless url is "latest"
  # image: ghcr.io/0rg4n1z4t10n/macos-uvm/base:27.2@sha256:…   # digest required for reproducible builds
  # image: ghcr.io/cirruslabs/macos-sequoia-base:latest        # Tart images are imported

hardware:
  cpus: 4                         # default: half the host's performance cores, minimum 2
  memory: 8GiB                    # default 8GiB
  disk: 100GiB                    # can grow a parent's disk, never shrink it
  display: { width: 1920, height: 1080, ppi: 144 }   # optional

user:                             # used only when from.ipsw (guest provisioning, macOS 27 host + guest)
  name: admin
  fullName: Admin
  password: { secret: UVM_BUILD_PASSWORD }   # env var or keychain item; never a literal
  autoLogin: true
  ssh: true

env:                              # build-time env for every step
  NONINTERACTIVE: "1"

files:                            # build context, shared read-only into the guest during the build
  context: .                      # directory relative to the Uvmfile; .uvmignore applies

provision:                        # ordered; each runs through uvm-agent
  - shell: |
      sudo systemsetup -setcomputersleep Never
      sudo mdutil -a -i off
  - script: scripts/xcode.sh      # path in the build context; runs as `user` unless `sudo: true`
    sudo: false
    env: { XCODE_VERSION: "27.1" }
    timeout: 90m
  - copy: { src: config/runner.env, dst: /Users/admin/.runner.env, mode: "0600" }
  - reboot: true                  # waits for the agent to come back
  - layer: tools                  # optional marker: end of a layer group (stacked images, macOS 27)

labels:                           # become OCI annotations on the manifest
  org.opencontainers.image.source: https://github.com/0rg4n1z4t10n/macos-uvm
  org.opencontainers.image.description: macOS 27.2 with Xcode 27.1 and actions/runner

runtime:                          # defaults applied by `uvm run`, overridable on the command line
  user: admin
  workdir: /Users/admin
  cmd: ["/bin/zsh", "-l"]
```

## Semantics

- Steps run in order. A non-zero exit fails the build, keeps the VM for inspection with `--keep-on-failure`, and
  otherwise deletes it.
- `shell` runs with `/bin/zsh -euo pipefail -c`. `script` copies the file in and runs it. Both accept `sudo`, `env`,
  `timeout`, `user`.
- The guest is shut down through the agent (`shutdown -h now`) and the build waits for the VM to stop before
  layerizing, so the disk is consistent.
- Secrets come only from the builder's environment or keychain (`{ secret: NAME }`) and are never written to the image
  config, lock file or logs.

## Uvmfile.lock

Written by `uvm build`, committed next to the Uvmfile:

```yaml
lockVersion: 1
from:
  ipsw: { url: "…", sha256: "…", build: "27C52", version: "27.2" }
  # or image: { ref: "…", digest: "sha256:…" }
context: { digest: "sha256:…" }       # digest of the build context tree
steps:
  - { index: 0, digest: "sha256:…" }   # digest of the step's definition plus referenced files
uvm: "0.0.1"
```

A build with an unchanged lock and a cached result for the same `from` digest and step digests can reuse that result
(step cache), the way Docker reuses layers.
