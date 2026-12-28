# Rosetta once more: eight ways in, three that hold

27 December 2026. Branch `claude/project-thread-0yh58v`. Details and sources: [rosetta-options.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-0yh58v/docs/apple-silicon/rosetta-options.md), and the design in [intel-guests.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-0yh58v/docs/apple-silicon/intel-guests.md).

**Question.** An Intel macOS guest on Apple silicon should be as fast as Mac apps under Rosetta. Can pieces of Rosetta, private ones too, get us there?

**What we found.**

- The open engine Hybrid Hypervisor translates the way Rosetta does and matches it on most single instructions that its authors timed. A whole guest still reaches only about half of Rosetta's share of native speed.
- The gap is in what surrounds the code: new programs, page faults, and translating everything again at each start. Rosetta's pieces don't help with these inside a guest. Keeping the translations does, and the engine already has the check that this needs.
- Apple's public kernel source names the processor bits that Rosetta uses. One of them, memory order, already works in our VM.
- Virtualization has a private class for a "custom CPU emulator". Nobody seems to have described it.

**What holds.** The processor bits, Rosetta inside an arm64 guest for Intel programs, and Rosetta as the referee of our tests.

**Dead ends, on paper.** Rosetta's runtime under an old kernel, a helper process beside the VM, Rosetta's translated files as input for another engine. Rosetta for Linux outside Apple's framework would mean getting round a check, so we didn't try it.

**Not run.** Nothing here has been on a Mac yet.
