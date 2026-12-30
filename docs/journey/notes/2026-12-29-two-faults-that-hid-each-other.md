# Two faults that hid each other

29 December 2026. All of macOS 10.15.7 as an Intel guest on Apple silicon, Terminal 8.5 s after the start.

The engine translates Intel code and keeps the result in a file, so the second start should be faster than the first. It was, by 2 s, until programs went into
the file too. Then the second start took as long as before, or longer. Nothing failed, no line in the log looked wrong.

A counter that we had added for another question gave it away: "1,201,174 blocks translated, 0 came back". Zero, and "kept" behind it: the file was written
at each end, 740 MB, and refused at each start, because a check said that at most half of the engine's room may be taken by old code. The check was ours.

The second fault came out the same hour. To keep a program's code from start to start, the program has to be at the same address, and we have an option for that.
It printed "2 places", and we had believed it. Then a new variant of the option, which looks for the call that draws the number, printed "0 places" in the same
kernel. So we read `_load_machfile` in nine kernels, from 10.7.5 to 10.15.7:

- 10.7.5 to 10.9.5 call `_random`, once or twice.
- 10.10.5 to 10.14.6 call `_read_random`, two to four times, and mask the result themselves. The function that says how far an address may move, the one that
  we had patched, is still there and nobody calls it.
- 10.15.7 has even `_read_random` inlined, and calls the generator through a pointer.

Now the number itself is replaced, in all three forms: by 0, or by one drawn once for each start of the VM.

What we take from it: an option that reports how many places it changed says nothing about whether they matter. It has to be looked at from the other side, here by the
addresses that programs really get.
