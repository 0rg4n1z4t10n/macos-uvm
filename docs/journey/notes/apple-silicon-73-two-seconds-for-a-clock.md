# Two seconds for a clock

2026-12-28, Apple silicon, macOS 27.3.1 in full

Between the start of the login window and the first sign of a login lay more than a second in which nothing seemed to happen. We had taken it for work.

The system's own log told it differently. We printed only the pauses of one program at a time, each with the line before and the line after. The login window's longest one ended with an answer from the window server. The window server's longest one began when it connected to a small service that keeps clocks in step for sound and video. That service waited for a driver in the kernel. And the driver said, word for word, "Timeout waiting for timesync node to match".

It looks for a clock device that a real Mac has. Our virtual machine has none, so the driver looks for two seconds and then counts by the processor's clock. We now name such a device in the machine's description, with the setting that leads to the same result, and the driver is content after five milliseconds.

The login didn't come one moment earlier. The driver now went on to its next step, taking a number from the first network card, and there it gives other cards one more second to show up. Before, the two seconds had covered that one. Only with both waits gone was the service there after 0.96 s instead of 1.93, and the login got as far 1.2 s earlier.

Then the stopwatch from outside, eight starts each in turns: the Dock after 3.8 s instead of 5.0, the first picture of the desktop after 5.8 instead of 6.8. For a minute the figures seemed to say the opposite. The switch is called `CLOCK_WAIT`, and `on` means that Apple's wait is back, which we had read the wrong way round.

What we took from it: a wait can stand in the shadow of a longer one. When taking out a pause changes nothing, look what stands where it stood.
