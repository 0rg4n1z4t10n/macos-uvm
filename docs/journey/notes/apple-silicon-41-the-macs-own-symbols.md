# The Mac's own symbols

27 December 2026, on Pedro's M5 Max with macOS 26.7.2, the VM with 27.3.1.

Pedro opened the full Safari in 0.0.42, and it crashed after two seconds. macOS draws its small symbols from one large file. Safari had asked for "interface.window.on.rectangle", and the file didn't have it.

Recovery brings a small file of symbols. Two days before, we had put the Mac's own large one in its place, on a small disk of its own, for an empty button of Calculator's. Our VM mounts its disks in the order in which they appear. That disk belongs inside a folder that another disk brings, so if the other one comes later, it covers the first.

So we thought we knew it: the large file gets covered, and Safari finds the small one. We wrote that fix, a test for it, and a comment that explained it. Then we asked the VM in six starts which file it saw. The order was random indeed. But Safari opened in the two starts where the large file was covered, and crashed in the one where it was there.

The large file is from macOS 26, and Safari 27 wants symbols that came with 27. The small one from recovery is of the same day as Safari. So the Mac's file is gone, and with it the race. Safari opened in three of three starts, with three different orders.

And Calculator's button, for which we had done all this? It's empty with either file. We don't know what it had been that we saw on the 26th.

A test now makes sure that no disk of ours belongs inside another one's folder.
