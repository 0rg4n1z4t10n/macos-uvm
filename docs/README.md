# macos-uvm docs

- [research.md](research.md): what exists (Virtualization.framework, Apple `container`, Tart, Lume, Anka, Orka),
  platform limits, and what they mean for this project.
- [design.md](design.md): architecture, components, paths, clone strategy, CI, and the decision log.
- [boot-time.md](boot-time.md): cold boot in about 3 s: measured numbers, limits, and ranked options.
- [apple-silicon-boot.md](apple-silicon-boot.md): the fastest routes on Apple silicon, ranked, with detail pages in
  [apple-silicon/](apple-silicon/). Why each setting and change was chosen: [decisions.md](apple-silicon/decisions.md). What another macOS version needs: [loader.md](apple-silicon/loader.md).
  What stands between us and 1 s on a real Mac: [one-second.md](apple-silicon/one-second.md).
  First timings on a real Mac: [measured.md](apple-silicon/measured.md).
- [fast-start.md](fast-start.md): the rejected saved-state approach, kept for save/restore facts, step cache and push costs.
- [hosts.md](hosts.md): free CI hosts that can boot macOS VMs, and running x86_64 guests on Intel Macs.
- [research/other-processor.md](research/other-processor.md): Intel macOS on Apple silicon, Apple silicon macOS on Intel, and why Rosetta can't do it.
- [apple-silicon/intel-guests.md](apple-silicon/intel-guests.md): the design for Intel macOS on Apple silicon, [where Rosetta can help](apple-silicon/rosetta-options.md), and [Apple's own setting for a processor emulator](apple-silicon/cpu-emulator.md).
- [runners.md](runners.md): ephemeral GitHub Actions runners on scale sets with JIT configs.
- [spec/manifest.md](spec/manifest.md): the `uvm.yaml` image manifest and a proposed lock file.
- [spec/oci-image.md](spec/oci-image.md): how a VM is stored in an OCI registry.
- [spec/agent-protocol.md](spec/agent-protocol.md): the vsock protocol between host and guest agent.
