# One line too early (31 December 2026)

Two of 268 Recoveries ended with a kernel panic in the first complete run of the automatic tests: 12.3 and 12.3.1, each time Language Chooser was opened. 12.2.1 and 12.4 pass.

**What the panic text said:** a read at address 0x20, and the program that ran was `nvram`. Language Chooser starts it to save the chosen language in the Mac's settings store (NVRAM).

**The cause, in Apple's public source (xnu 8020.101, `IONVRAMV3Handler::setVariable`):** the function sets `v3Entry` to null, and its first question is whether `v3Entry->header.guid` is the system's. The guid lies 0x20 bytes into the entry. In 12.4's source the same line asks the function's own argument instead. The line is only reached when the store has a part for the system.

**Why only our VM:** we make the store. Up to 12.2.1 it had the old form (CHRP), from 12.3 on the new one (V3), because 12.3 is the first that knows it. It was the first that knew it, and it knew it with this fault. **[guess]** Macs of that time still had the old form, or nobody would have got past setting a language.

**The cure:** 12.3 and 12.3.1 get the old form too. Their kernel has a reader for it, with the names that we use, and that reader has no such line. No byte of the kernel changes.

**How sure:** the address, the program and the versions all fit the source. The loader's test on Linux checks which version gets which form. **Later that day** the owner's Mac showed it: both versions pass, Language Chooser included.
