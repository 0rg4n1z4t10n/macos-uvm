# Half a second per folder

29 December 2026. macOS 10.12.6's Recovery needed 10.6 s to a shell in Terminal, and for most of it no processor had anything to do.

**The wrong guess.** macOS holds back disk reads of programs of low rank, so we took that brake for the cause. A start without it was no faster.

**The find.** A small program in the VM looked every 40 ms at what the window server was doing: it stood in `stat` and `getattrlist`, questions about plain folders. A second one asked the same question itself, once as each of three users. Root had its answer at once. The other two waited 0.50 s, again and again.

Apple's public kernel source has the reason. For anybody but root the kernel asks a service which groups that user is in. A Recovery starts its windows before that service. Then the kernel sleeps for half a second, a kindness to the service on a busy machine, and goes on without an answer. The next question sleeps again.

**The cure.** The VMM takes that sleep out of the kernel after loading it, in memory only. It finds the place by the text beside it, in all nine kernels from 10.7.5 to 10.15.7. The answers stay the same.

**What it gave.** 10.12.6's shell after 4.4 to 4.8 s with another VM at work, and after 3.0 to 3.4 s on a calm Mac. The morning before it was 20.

**An aside.** The next change to the engine let each jump through a pointer remember where it went first. It crashed the kernel at once in our Linux tests, whichever word of it was left in. The change was right. QEMU 8.2 puts what the instruction `stlur` stores in the wrong place, which seven lines of C showed. Builds for the tests now leave that instruction out. On the Mac the change then gained nothing, and Pedro asked us not to go toward an engine that guesses. It went out the same day.
