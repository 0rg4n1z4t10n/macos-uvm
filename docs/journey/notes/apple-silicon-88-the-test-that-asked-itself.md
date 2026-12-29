# The test that asked itself

29 December 2026, Rosetta in macOS 27.3.1 in our VM. The cure for note 87.

The same afternoon that Project Malum's test showed NaN to be equal to every number in our VM, all four of its programs gave the Mac's own answers, in the full system and in Recovery. The way there had one big detour, and it was our own doing.

**The first idea worked at once, for half.** After a comparison Rosetta's flags are "Z and not C" when two numbers can't be compared, and never otherwise. So the two instructions that fetch the missing flag became two others that work it out. Apple's own Intel libraries come translated, in signed files. The kernel checks each of their pages, in a function that we had emptied long ago. Now it makes the change instead, in memory.

**Then the detour.** For whole numbers the flag (PF) means something else: an even number of ones in the lowest byte. We wrote a test for that, with 342 kinds of instruction and way of reading. It said: all right, in the VM too, without any change. So the processor does fill the flag after whole numbers, we thought, and only comparisons lose it. Every change that we then made for whole numbers turned the test red, in ways that made no sense. A zero had an odd number of ones.

The test worked out the right answer with the compiler's own function for it. On Intel, the compiler does that with the flag PF. The test asked the flag if the flag was right. With PF always 0, question and answer were wrong together. Our older test, with its 400,000 adds, had the same fault. That's why note 87 could say that PF is right there. It never was. The hypervisor gives a VM neither this flag nor its neighbour, ever.

**What we do now.** Rosetta hands each instruction that it writes to one small function. Ours stands before it, looks back for the instruction that set the flags, and works PF out of its result, if that's still in a register. Four short instructions, and only where a program reads PF, which few do after whole numbers.

**A signal in between.** With all lines right, about one signal in twenty still made a round go wrong when it arrived between the comparison and the reading. Rosetta then translates the rest anew, from the middle. The reading is the second instruction of that piece, and our check wanted at least three before it. One number was too big.

The lesson: a test needs a judge who doesn't sit in the dock. If a test turns red in ways that make no sense, ask the test first.
