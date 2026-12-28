# One bit that Apple found later

*28 December 2026, around 1 in the night, on the owner's M5 Max. Commit d0f5c904.*

While we measured what our picture copying costs on macOS 11.3, the picture froze after a second or two of scrolling. We suspected our own work first. The copying helper could be held still, and it froze all the same.

What the window server was doing: nothing. Its main thread waited for a group of drawing jobs, 7 or 8 pieces of the picture. All its workers were asleep. The number of processors decided it: with 1 it never happened, with 2, 3, 4 and 6 always, with 8 never.

**Three dead ends.** A test program of ours that made the same calls ran more than 200,000 rounds without losing one. Tests of waking and waiting passed. Eight programs that kept all processors busy didn't wake the queue.

**The look that helped** was at the queue itself, in the memory of the stuck window server: the jobs were in it, and the count of workers on their way was 0. Nobody had been asked to come, and nobody would be.

In libdispatch a worker that arrives does two things: it takes itself off the count of awaited workers, then looks at the queue. Who puts work into the queue does two things too: puts it there, then looks at the count. If each sees the other's old state, the sender asks for no worker and the worker finds no work. The processor may let that happen unless the instruction says that the order matters. In `_dispatch_worker_thread2` it doesn't say so.

We changed three instructions in the memory of the running window server to their ordered forms, and it stopped freezing. Writing the same three back unchanged didn't help, so it wasn't the writing. One of the three was enough.

Then we looked at 27.3.1: Apple has that one instruction in its ordered form, `ldadda` instead of `ldadd`. We searched the system disks of twelve releases for it. 11.0.1 to 12.6.1 have the old one, 13.0 and later the new one. So Apple found it too, and cured it with one bit, in 2022 at the latest.

The app now sets that bit in the library cache of the older releases. With it 11.3 scrolled through 14 runs of 8 seconds with 2 to 6 processors.

**What we don't know:** why our test program never met it, and whether it explains hangs that we saw in 11 and 12 and never understood. It doesn't explain Safari's empty page on 12.0.1.
