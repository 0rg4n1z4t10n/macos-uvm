# "Not a number" was equal to one

29 December 2026, Rosetta in the full macOS 27.3.1 in our VM.

We had written that Rosetta calculates rightly in our VM, but for one flag that hardly any program reads (AF). We had tested 400,000 additions and subtractions, NaN in `min`, small numbers, threads and signals. It was wrong.

**Who found it.** Pedro pointed us to [Project Malum](https://github.com/Cam396/ProjectMalum), macOS on a Raspberry Pi 5. Its processor lacks everything that Apple built into its own for Rosetta, so its authors had to find out what Rosetta takes from there. They keep four small test programs with the answers of an M1. We read them, built them from source and ran them in the VM and under the Mac's own Rosetta.

**What they showed.** Three find nothing wrong: 215 results are the same, 225 with the AVX instructions, and no round went wrong in ten seconds of signals. The fourth differs in 36 of 65. It compares numbers with NaN, "not a number". An Intel processor answers "equal", and says with a second flag (PF) that the two can't be compared. In our VM the second flag stays 0. So NaN equals everything: `isnan` says no, and the test with which JavaScript engines pick small whole numbers takes NaN for one.

**Why our own test missed it.** It read PF too, but after adding, and with `pushf`, which stores all flags. There Rosetta works it out by itself. After a comparison it takes it straight from the processor, from a bit that only Apple's processors fill, and only in a mode that the hypervisor doesn't give a VM of ours. We tested the flag and not the way to it.

**What it means.** An Intel program that may meet NaN can't be trusted in the VM until this is cured. Nothing complains, which is the worst kind of fault. An idea for a cure is in `docs/apple-silicon/rosetta.md`.

The lesson: a test of one's own asks what one has thought of. Somebody with a machine that lacks more had to think of more.
