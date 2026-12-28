# Work that nobody waits for

27 December 2026, on Pedro's M5 Max, power mode unknown.

With the sandbox rules kept, Web Browser opens in 0.70 s on 27.3.1. We looked again at what all processors do in the last 0.38 s, 2,000 times a second, and found two things that looked like easy gains. Neither was one.

**A faster screen.** The app stops for up to 35 ms right before its first real picture. The guest's window server works in steps of 1/60 s, so we told macOS that its screen shows 120, 240 or 480 pictures a second. It believed that, and its own functions said 240. Every rate gave the same start time within 20 ms, and the faster ones were rather slower: Web Browser 710, 707, 716 and 724 ms, Disk Utility 759, 755, 770 and 778 (7 starts each, in turns). The screen stays at 60.

**A kept file that macOS threw away.** WebKit's graphics helper translates its own sandbox rules at each start, 40 ms of work, although we give it the finished file from last time. It throws our file away, because WebKit takes it only from a folder that macOS protects under WebKit's own mark, and tar loses that mark. macOS has a function that puts it back (`rootless_convert_to_datavault`). With it the helper accepts the kept file. The start took 712 ms with it and 708 without (9 starts each, in turns), because the app never waits for this helper before it draws. So we left it out.

The lesson for the rest: with free processors, only what the app's main thread does or waits for counts. What is left there is many small things, the largest about 10 ms, and none of them is one program's fault.
