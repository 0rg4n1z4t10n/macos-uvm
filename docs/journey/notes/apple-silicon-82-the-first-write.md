# The first write

29 December 2026. The question was where a single app out of all of macOS 27 loses time before its window is there. launchd's own list of steps showed one, `systemstats`, that took 225 ms. Started by hand, the same program needs 3 ms.

So it waited for something. Emptying its folder, which had 483 files, changed nothing. Then every write of the VM's disk got a time beside it, and the very first line said it: 4 KB, 141 ms. The second write took 0.1 ms.

The Mac does the same without a VM: copy a large file as a clone, write 4 KB into it, wait 0.12 s; every write after that is quick. We make such a copy for every start.

The first try at a cure wrote to the wrong file, and four starts in turns said "no gain", rightly. The writes don't go to the disk's file but to one beside it. Written to that one, 32 bytes that never change, the start got 0.09 s shorter.

On the way two of our own switches turned out to be wrong. With Bluetooth's service switched off, macOS's sound service asks for it without a pause, 422,000 log lines in 2 s, for as long as the app runs. No picture shows that and no start gets slower by it. Only counting who writes to the log did.
