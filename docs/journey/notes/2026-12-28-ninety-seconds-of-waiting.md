# Ninety seconds of waiting for a keyboard

*28 December 2026, Intel guests on Apple silicon*

The first window of an Intel macOS on Pedro's M5 Max took 125 seconds. The obvious reason was our engine: everything in the VM is Intel code that is translated on the way. We had a list of things to make faster in it.

Then we read the log with the times beside it. The language window's program said that it was waiting for a Bluetooth controller. Thirty seconds later it said so again, and thirty seconds after that a third time. A Mac without a keyboard and a mouse on a cable gets that treatment: Apple waits, so that one can pair a wireless one. The VM has neither keyboard, nor mouse, nor Bluetooth. It would have taken the same ninety seconds on the fastest Mac that will ever be built.

The program's own text names `lca_has_keyboard` and `lca_has_mouse`. That looked like the cure, we wrote it down as one, and the next start waited just the same. We had read words, not what is done with them. So we wrote a small reader that shows, for each word in a program, which part of it uses the word and what comes before and after. It took a minute to see that both are looked up only after the wait is over. Nothing that one can set comes before it.

What did help was the other half, a language in the VM's settings store. It took away the language window and one of the three waits. For the other two there is only the way round: our own agent opens Terminal, and Apple's installer isn't started at all. Then the window is there after 36 seconds.

The second find is of the same kind. A driver for the processor's power looks for another driver that a VM never gets, and gives up after five seconds. In that second everything else goes on, the graphics and the copy protection too. A Mac says in its hardware description which of two power drivers is meant for it, ours said nothing. Now it can.

What is left is Apple preparing for things that nobody asked for: 25 small RAM disks over folders of a disk that may not be written, and the descriptions of 380 drivers, read one by one at each start for a machine that needs a few dozen of them.

Without the RAM disks, and with the list of drivers made once by Apple's own tool, the window came after 15.5 seconds, and there was a shell in it. From 125 to 15.5 without one faster instruction.
