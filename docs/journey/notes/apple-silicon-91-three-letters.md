# Three letters

*30 December 2026, macOS Boot Test after 0.0.62*

Pedro let the automatic test run through sixteen Recoveries while he did something else. All of them started. In 11.7.11 Disk Utility drew its window and never listed a disk.

In the VM the reason stood in a report of Apple's own disk service. It takes a disk's name, cuts off the first four letters, "disk", and expects a number behind them. Our start disk lay in memory, and there it's called `md0`. Three letters, nothing to cut, and the service ends. It's started again, asks again, ends again, and Disk Utility waits.

We had put the disk into memory to save time. As a real disk, whose changes are thrown away, it costs 0.05 s and the list is there.

The same evening a second question: why is Terminal in 12.7.6 sharp and in 11.7.11 not? Because macOS 11 has no driver of its own for our card in Recovery, so its window server makes up a display, 1920 by 1080, one pixel for each point. None of the ways we tried to tell it otherwise did anything. What worked was not to tell it: a program may make a display too, of any size, with two pixels for each point. Ours does that now while the app is still starting, and the window server throws its own away. The first window comes as early as before, within 0.02 s. It went out again the same night: four times as many pixels are four times the work for a processor that draws them, 1.3 s instead of 0.3 for four seconds of scrolling, and Pedro would rather have it fast than fine.
