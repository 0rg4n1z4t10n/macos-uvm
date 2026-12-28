# Sixty of sixty, and still wrong

27 December 2026, the owner's M5 Max on mains power, in a sandbox, load 2 of 18 processors. Twelve versions of macOS, 12.0.1 to 27.3.1.

Twelve versions started five times each, and all sixty starts answered our first command. We had written that down as a success. One thing didn't fit: macOS 13 to 15 took 1.8 to 2 s, all others 0.13 to 0.35 s.
Following those 1.65 s showed that the success was hollow.

**Wrong guesses first.** All processors were idle, so somebody waited. Apple's loader asks the kernel's check of signed images for a word at that point, and that check opens a gate only after the encryption device is there. It fitted
well. Then our monitor put a time on each of these calls: the gate opened after 0.1 s. The settings store and the kernel's own load of process 1 were innocent too.

**Thirty times fifty milliseconds.** So the monitor wrote down every time a thread of the kernel stopped running, and where in the program the call had come from. Process 1 slept thirty times for 55 ms. The names in Apple's loader told the
rest: `_ignite` wants to open `/dev/null` for input, output and errors, and tries each ten times.

**Why can't it open /dev/null?** Because nothing in `/dev` worked. `ls /dev` said "Input/output error" in the VM that had passed our test: `echo` needs none of it. We let the monitor watch what 662 functions of Sandbox return and looked for
that error. Sandbox wanted to know which disk is protected, found none, since we start from a RAM disk, and refused everything. In a restore system it doesn't ask. launchd tells the kernel that it is one, and our small system has no launchd.
Our loader now writes that one word before the start. 1810 → 138 ms for 14.6.1, and `/dev` works.

**The shell that hung.** With 12 and 13.0 it wasn't enough: `echo` answered, a shell never did. One processor was busy all the time, at the same instruction, a jump to itself. The kernel changes a processor register before it runs
a program without pointer authentication, compares it with what it expects, and stops for ever if they differ. It expected a bit that M1 and M2 have. The M5 hasn't. No fault of ours and none of Apple's: that macOS
never ran on this chip. We took the bit out of the expected value where the register is read back. Our first try took it out in a sixth place too, where the kernel builds both sides itself, and then nothing started at all.

**What we take from it.** A test that only asks for a sign of life finds dead systems alive. The test now works in a shell, writes to `/dev/null`, reads random numbers and keeps a file: 60 of 60, again, and this time it means something.
