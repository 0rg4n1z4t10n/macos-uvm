# The other processor: Rosetta can't, others already have

26 December 2026. Branch `claude/project-thread-0yh58v`. All details and sources: [other-processor.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-0yh58v/docs/research/other-processor.md).

**Question.** Can Rosetta start a kernel of the other processor, so that OS X Mavericks runs on Apple silicon and macOS 27 on Intel?

**What we found.**

- Rosetta translates Intel programs and nothing else. It has no way to run a kernel, and Apple ends it as a general tool after macOS 27.
- Others have done both directions without it. Mavericks runs on Apple silicon with an open engine that translates inside a VM, four to nine times as fast as QEMU for computing. macOS 27 starts in QEMU on an Intel-type PC in about two minutes.
- macOS 27 on Intel without emulation always came with macOS 26's drivers mixed in, which the project's owner doesn't want.

**What we tried.** The kernel of OS X 10.9.5, built from Apple's public source, on GitHub's arm64 Linux machines in QEMU: our first program after 0.9 s, 10 of 10 starts
([run 52009420263](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/52009420263)). A VM of the other processor computes 8.5 to 9 times slower than native in QEMU, and page faults cost 17 to 19 times as much.

**Dead ends.** Rosetta for a kernel. FEX and Box64 for a whole system, since both only know programs. Trying a VM-based engine on GitHub's arm64 machines, since these have no KVM.
