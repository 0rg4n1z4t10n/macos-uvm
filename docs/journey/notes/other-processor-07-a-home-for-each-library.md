# A home for each library

29 December 2026, 09:00 to 10:30 UTC. Builds met Rosetta's time only with fixed addresses. macOS draws them anew for each process, and that cost us 3 of 5.6 s: every piece of translated code was copied to its new address.

**Translate for home, add the way.** A program moves as a whole. So it gets a home, an address no process uses, and its code is translated for that. Each process notes how far away it has the program. Code that needs one of the program's addresses loads that distance and adds it, in the three words that the address took before.

**Right and no faster.** All tests on Linux passed, and on the Mac nothing was gained. A count that we had put in for this said why: 14,000 pages found at home, 605,000 not. There was room for four things that move in a process: the program, the loader, two more. The test system has no cache of its libraries, so Apple's loader maps each as a file and leaves zero to seven random pages before it. In its public source that is one line. 40 libraries, 40 distances.

**Whose page is it?** So we have to know which library a page belongs to. The engine sees only pages. But every program and library of macOS begins with a header that says how long it is, and that header lies in memory before the code. The engine walks back from a page to the nearest one. If it's fooled, nothing breaks: a page fits only where the process's distance is right, and else it's copied as before.

**A test that was too kind.** Ours had two programs and no headers. Now it has eight libraries with random pages between them, in 24 processes, and showed the old engine's trouble at once: 636 pages not at home, and none with the new one.

**The last tenth.** 2.85 s against Rosetta's 2.73. Samples said that 8 % of the time went into the ten instructions that search the lookup table. The distances stood among its first entries, and a search that began there ran through them. They have a place of their own before the entries now: 2.58 s against 2.55, and 0.77 against 0.71 with four files at a time.

**What it means.** The option for fixed addresses, which made a VM quicker and weaker, isn't needed any more.
