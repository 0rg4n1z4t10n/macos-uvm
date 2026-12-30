# 14. An instruction that fell off its page

30 December 2026, past midnight. In Boot Test 0.0.62 Safari of 10.14.6 had passed on Pedro's Mac. Two hours later, in the test session on the same Mac, it crashed in every start, and Disk Utility with it: signal 4, an unknown instruction.

The step that had just changed was the keychain (note 13), so the keychain was the first suspect. It was the wrong one. Without it Safari crashed too, and so it did with the complete set of files from 0.0.62. The crash report pointed elsewhere again, at a message about sandboxing that has nothing to do with it.

One line in the log had the answer the whole time: `unknown instruction at 0x108446ffc: 66 48 0f 3a 00 00 00 00`. The address ends in `ffc`. Four bytes of the instruction are on one page, the rest on the next, and the next page wasn't in memory. On a real processor that is a page fault: macOS brings the page and the instruction runs again. Our engine's decoder looks at the third byte of these newer instructions to see which one it is. It found a zero there, as nothing had come, didn't know an instruction by that number, and said "unknown" before it said "not all here". Whether a page is in memory already is luck, and so the fault came and went by the hour.

The cure is one step in the decoder: the third byte counts as read before the verdict. The check was worth more than the cure: two million random instructions, each decoded whole and then cut at every byte, have to end in a page fault at the cut. That found the same slip in two more places nobody had met yet, one of them in 32-bit code.

What it teaches: when a test passes for one person and fails for another, ask what differs that nobody chose, such as what is in memory. And a fault next to the last change isn't always from it.

*Added later: the engine in Boot Test 0.0.62 to 0.0.65 could put a few bytes in the wrong place ([note 15](other-processor-15-a-few-bytes-in-the-wrong-place.md)), so a failure of an Intel version from those builds that comes and goes counts only once 0.0.66 shows it too.*
