# A compiler that is always new

*Intel macOS on Apple silicon, 28 December 2026*

Our small jobs ran nearly as fast as under Rosetta. Then Apple's 10.15.7 built a piece of uvm with Apple's own clang on an M5 Max, and took 9.8 s where Rosetta took 2.5. With four processors it was worse: 7.0 s against 0.7.

The small jobs hid it because each ran its few pieces of code millions of times. A compiler does the opposite. It runs a lot of code, each part a few times, and ends. For the next file it starts from nothing. Rosetta has translated the file on disk once and for all; our engine translates what runs, for each process again. Three builds took 7 million pieces.

The four processors were explained by the same count. The engine has one translator with one lock on it. 5.9 of the 9.8 seconds are spent in there, one processor at a time, and only the rest gets shorter.

macOS's setting for debuggers, which starts a program at the same address each time, had just brought the start of a small program from 11.3 to 5.2 ms, level with Rosetta. It needs no change to the kernel. Now our agent can use it for commands, if one asks for it, and everything a command starts inherits it: make, clang, the linker. The engine then finds the pieces that the last clang left, compares them with the memory and goes on. What that brings for the build is the next thing to measure.

Two dead ends on the way. We taught the engine to pass on the pieces of an ended process to the next one, wherever it lands, and were sure that it would matter. In a test with many idle processes it saved 13 %. In one that looks like a build it saved nothing, since the engine reuses the same few places anyway. And for a while the engine brought back no piece at all in that test: with little memory beside the VM's it switches the whole thing off, and our Linux machine is small. The same will happen on a small Mac.
