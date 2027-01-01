# The same code, translated for each process

*Intel macOS on Apple silicon, 28 December 2026*

Twelve small jobs ran in Apple's 10.15.7, under Rosetta and natively on an M5 Max. Plain work was as fast as under Rosetta, 0.98 to 1.31 times its time. A new process took 1.5 times as long and a new program 2.2 times.

The engine counts what it does, and the count said it: 900 pieces of code for each process that only started and ended, 73 % of which had been translated for the process before and lay unchanged in the same memory. The engine has a table for just this case. It finds a piece by its address and its process, mixed into one number; but the process was added where the next step cuts it off.
So each address had one place for all processes. With one process after another nobody notices. A shell, or our test, has two or three taking turns, and each threw the others' pieces out.

One line mends it. While there, we let all pieces of a page come back when one is wanted, which halves the stops. On an emulated Mac, 100 processes in turns now translate 63 to 134 pieces again and not 1,439.

Programs are another matter: the kernel puts each at a new random address, and code made for one doesn't fit another. An option was to draw the same address each time.

On the M5 the first half held: a process that ends at once went from 2.61 to 1.65 ms, from 1.5 times Rosetta's time to 0.9. The second half did nothing at all: starting a program stayed at 12.6 ms, with the option and without. The option changed two small functions of the kernel. In the kernel that we build ourselves the program loader calls them, and there it worked. Apple builds its kernels with an optimizer that copies such small functions into their callers, so the changed ones were still there, by name, and nobody called them. The lesson: before changing a function in Apple's kernel, look whether anything calls it. A small script does that now.

The better way was there all along: macOS starts a program without random addresses when it is asked to, for debuggers, and all that this program starts inherits it. No change to the kernel at all. Whether it brings the estimated 5 ms is still to be measured.
