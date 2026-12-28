# Ninety seconds of waiting for a keyboard

*28 December 2026, Intel guests on Apple silicon*

The first window of an Intel macOS on Pedro's M5 Max took 125 seconds. The obvious reason was our engine: everything in the VM is Intel code that is translated on the way. We had a list of things to make faster in it.

Then we read the log with the times beside it. The language window's program said that it was waiting for a Bluetooth controller. Thirty seconds later it said so again, and thirty seconds after that a third time. A Mac without a keyboard and a mouse on a cable gets that treatment: Apple waits, so that one can pair a wireless one. The VM has neither keyboard, nor mouse, nor Bluetooth. It would have taken the same ninety seconds on the fastest Mac that will ever be built.

The program's own text names two kernel arguments, `lca_has_keyboard` and `lca_has_mouse`. We found them on a Linux machine, by looking through the program for words that belong to it. Nothing of Apple's has to be changed.

The second find is of the same kind. A driver for the processor's power looks for another driver that a VM never gets, and gives up after five seconds. In that second everything else goes on, the graphics and the copy protection too. A Mac says in its hardware description which of two power drivers is meant for it, ours said nothing. Now it can.

What is left is about 30 seconds, and some of that is Apple's installer getting ready to install. Whoever wants a Terminal needs none of it.

Neither cure had run when this was written.
