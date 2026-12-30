# As fast as Rosetta, and the crash that came with it

29 December 2026, morning. The goal was each job within 125 ms of Rosetta. The build of 24 C files stood 1.2 s behind at 07:45 and 30 ms behind at 08:34, with fixed addresses.

**Ask the processor where it is.** Counts had told us what the engine does often, not what takes long. A thousand samples a second, each with the place in our code, showed that only half the time was the compiler. The rest was ours: looking up where a jump leads, asking for shared code, coming back from page faults.

**A cut that gained nothing was still right.** Jumps to another page now compare a tag in place of a search. It gained nothing, because a third of the code was still made anew for each process, and its ways with it. Two small rules were to blame: code in the last bytes of a page, and libraries at more than four addresses, stayed private. With both gone, the tags paid off too.

**Fewer words, not better words.** We had looked for slow instructions. The compiler's code waited for the processor's own instruction cache, so the cure was to have less of it: the same 2 MB of Intel code took 1.57 million ARM words and takes 0.62 million now. Most of the waste was code written twice, for a jump into the middle of what was there already.

**A test that knows the answer.** Leaving flags out is easy to get wrong and hard to see. 2,500 functions of random instructions hand flags over jumps, calls, stores and page faults; an Intel processor says what they give, and our engine has to give the same.

**The crash.** With macOS's own addresses, three of nine VMs died. A program that is stopped by a page fault goes on in the middle of its translated code, since that morning. The list of translated code gets emptied when it is full, about once a second with random addresses and never with fixed ones, and a program that was away at that moment went on in code that no longer counted. No test had found it, as none of them fills the list. The new one (`away.c`) makes it so short that it's emptied all the time: the old engine dies at the first emptying, the cured one doesn't.

**A trap in the test machine.** QEMU 8.2.2 fills memory far beyond the end with the processor's new instructions for that (`SETP`, `SETM`, `SETE`) if it is interrupted in them. Its Linux gets `arm64.nomops` now. It also writes to a wrong place with `STLUR` and a negative offset.

**A sound server that sleeps.** Terminal's window came 2 to 3 s after its shell in the oldest recoveries. A small program that reads the stacks of waiting programs named the cause: Terminal asks Apple's sound server, and that one sleeps for 2 s in the hope of a sound device.
