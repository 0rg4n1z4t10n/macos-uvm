# A compiler that is always new

*Intel macOS on Apple silicon, 28 December 2026*

Our small jobs ran nearly as fast as under Rosetta. Then Apple's 10.15.7 built a piece of uvm with Apple's own clang on an M5 Max, and took 9.8 s where Rosetta took 2.5. With four processors it was worse: 7.0 s against 0.7.

The small jobs hid it because each ran its few pieces of code millions of times. A compiler does the opposite. It runs a lot of code, each part a few times, and ends. For the next file it starts from nothing. Rosetta has translated the file on disk once and for all; our engine translates what runs, for each process again. Three builds took 7 million pieces.

The four processors were explained by the same count. The engine has one translator with one lock on it. 5.9 of the 9.8 seconds are spent in there, one processor at a time, and only the rest gets shorter.

macOS's setting for debuggers, which starts a program at the same address each time, had just brought the start of a small program from 11.3 to 5.2 ms, level with Rosetta. It needs no change to the kernel. Now our agent can use it for commands, if one asks for it, and everything a command starts inherits it: make, clang, the linker. The engine then finds the pieces that the last clang left, compares them with the memory and goes on. One file at a time went from 10.2 to 5.7 s.

With four processors it went from 8.2 to 6.6 s, slower than with one. We had expected 2. The engine's count showed the reason: every process had a copy of its own, clang's driver and the compiler that it starts, times four. Pieces were made again while the same ones were running next door, until the store was full and all were thrown away, four times over.

So the pieces now belong to the page of code and not to the process, once a second process has come to the same page. The difficulty isn't sharing them, it's knowing when a process may use them. Two programs can have the same page here and different pages next to it, so a direct jump from one page to the next would be right for one and wrong for the other. Shared pieces never do that: each way out of a page asks the table of the process that runs. And a process gets a page's pieces into its table only after its own page tables have led to that memory.
We wrote a test whose processes do everything they can to break it, and then broke the rule on purpose to see whether the test notices. It did, 2,300 times.

On the M5 the same build with four processors then went from 6.6 to 3.8 s, and the pieces to translate from 3.8 million to 0.46. With one processor it went from 5.7 to 5.5, which is nothing. So for one processor the translator had already stopped being the reason, and we had gone on looking at it because it was the reason before.

Two dead ends on the way. We first taught the engine to pass on the pieces of an ended process to the next one, wherever it lands, and were sure that it would matter. In a test with many idle processes it saved 13 %. In one that looks like a build it saved nothing, since the engine reuses the same few places anyway. And for a while the engine brought back no piece at all in that test: with little memory beside the VM's it switches the whole thing off, and our Linux machine is small. The same would happen on a small Mac.
