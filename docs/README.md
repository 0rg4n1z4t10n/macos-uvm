# macos-uvm docs

- [research.md](research.md): what exists (Virtualization.framework, Apple `container`, Tart, Lume, Anka, Orka),
  platform limits, and what they mean for this project.
- [design.md](design.md): architecture, components, paths, clone strategy, CI, and the decision log.
- [boot-time.md](boot-time.md): cold boot in about 3 s: measured numbers, limits, and ranked options.
- [fast-start.md](fast-start.md): the rejected saved-state approach, kept for save/restore facts, step cache and push costs.
- [runners.md](runners.md): ephemeral GitHub Actions runners on scale sets with JIT configs.
- [spec/manifest.md](spec/manifest.md): the `uvm.yaml` image manifest and a proposed lock file.
- [spec/oci-image.md](spec/oci-image.md): how a VM is stored in an OCI registry.
- [spec/agent-protocol.md](spec/agent-protocol.md): the vsock protocol between host and guest agent.
- [journey/](journey/README.md): the history of the project from its first day: timeline, chapters, dead ends, open questions.
