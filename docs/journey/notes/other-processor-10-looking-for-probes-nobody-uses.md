# Looking for probes nobody uses

29 December 2026, evening. All of macOS 10.15.7 took 5.4 s to Terminal's window on the M5 Max, and 5.4 is a hard number to attack: a hundred programs start, eight processors are busy, and no single thing stands out.

**What helped was one picture.** A start in which the VMM notes, a thousand times a second, what each processor is doing. We had read such notes for the whole start before, and the answer was always "a bit of everything". This time we cut them into stretches of 50 to 500 ms and asked of each: how many processors work here, and on what?

**The finds, in their order in the start.**

- For the first 40 ms nothing of macOS ran at all. Our own VMM was reading the translations of the last start, with one thread.
- From 140 to 200 ms one processor sat in one function, `sdt_early_init`. The kernel looks among its symbols for the places where DTrace, a tool for watching a system, may put its probes. For each it goes through all symbols again to learn which function it is in. Nobody in our VM asks for them.
- From 2.45 to 2.9 s one processor computed SHA-512 while the others had little to do. The log-in checks the password, and does so twice. macOS had chosen 67,567 rounds when it made the user, to make guessing slow. For a log-in that types a password it reads from a file, that protects nothing.
- Through the whole start 4 % went into hashing pages of signed code.
- In the busy second half processors queued for one lock of ours. Most of those who took it only set or cleared a mark in a page table that macOS alone reads.

**The cures** are short: more threads, a return at the head of one function, 1,000 rounds in place of 67,567, "good" as the answer for each page, and a store that swaps one word without the lock. The two in the kernel are options, since one of them lets a program run that was changed after it was signed.

**What it gave.** 5.3 to 5.7 s against 6.0 to 6.8 in the same busy minutes on the Mac, and 1.8 s in place of 1.9 for the Recovery. The lock alone showed nothing in a start, and 6 % in a build of four files at a time.

**A wrong reading on the way.** Eight processors seemed to be busy from 0.6 s on. Part of that was our own idle loop, which had moved to another place in the code since the script that reads the notes was written. From 1.6 to 3.2 s two to four of them work, and the start waits for one program after the other. That stretch is next.
