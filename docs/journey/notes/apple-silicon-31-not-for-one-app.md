# Not for one app

27 December 2026, boot test 0.0.39

The night's biggest single cut lasted half an hour. Terminal's own settings, kept from its first two starts, had brought its window from 1.23 s to 0.83. Then Pedro read about it: "Please, avoid writing too much application-specific optimizations.
That's not sustainable when we try a full boot of macOS or 3rd-party applications that we've never seen before."

He is right, and the find itself says so. It works because we know which file Terminal writes, and that it takes two starts. For the next app we would have to look again, and for an app that nobody has seen before there is nothing at all.

So it's off now, behind a switch, and the figure we quote went back up to about 1.15 s. The rule from here on, after a milder second message: a cut may help only some of Apple's apps, but more than one. If the
settings of a first start can be kept for any app, without knowing its name, they may come back.

**What stays from it:** the way it was found. Reading whole chains of calls from outside the VM works for any program.

**What we have to ask of the older cuts now:** the read-ahead lists and the compiled graphics programs are made without knowing the app, but one set per app, by its first start. What does an app get that starts for the first time? We don't know yet.

**A dead end from the same hour:** macOS's old logging service does 127 ms of work in each start while all processors are busy, so it looked like a sure cut. Without it the start took 741 ms instead of 745. It works beside the start, and nobody waits
for it. How much a program works says little about what it costs.
