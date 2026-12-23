# macos-uvm docs

- [research.md](research.md): what exists (Virtualization.framework, Apple `container`, Tart, Lume, Anka, Orka),
  platform limits, and what they mean for this project.
- [design.md](design.md): architecture, components, paths, clone strategy, CI, and the decision log.
- [fast-start.md](fast-start.md): starting VMs and building images in seconds with per-host snapshots and a step cache.
- [runners.md](runners.md): ephemeral GitHub Actions runners on scale sets with JIT configs.
- [spec/manifest.md](spec/manifest.md): the `uvm.yaml` image manifest and a proposed lock file.
- [spec/oci-image.md](spec/oci-image.md): how a VM is stored in an OCI registry.
- [spec/agent-protocol.md](spec/agent-protocol.md): the vsock protocol between host and guest agent.
