# One after the other

29 December 2026, macOS 27.3.1's apps on Recovery's quick start, M5 Max.

A single app of the full system took 2.7 to 3.0 s from the click to its picture. The boot was over after less than a second of that, and the app alone took 1.0 to 1.2 s to its window. What does an app do for a second on such a fast machine?

**Apple's own tool came too late.** `sample` waits for a program by its name, but by the time it has read all symbols, the window stands. So we wrote a small one, [uvm-stand](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/arm64-boot-test/lab-tools/stand.c): it waits, notes the stack every millisecond, and looks up the names only at the end.

**Calculator waited for 0.6 s of its first 1.0 s.** For the program that sets up its sandbox (0.18 s), for Apple Events, the fonts, the window manager, the Dock's place, each time for a service that launchd starts only when somebody asks. One question after the other, and each answer cost a program start. With these services started beside each other while the user's session opens, Calculator put up its window 0.4 s earlier.

**And the picture came no earlier.** The window server was busy then: 0.25 s and more in one job on the graphics card, an effect for the desktop behind the window. In our test that job was compiled anew at each start, because the lab threw away the compiled programs that the app keeps for the next start. With them kept, the job is over in 2 ms. So two hold-ups stood behind each other, and curing one alone showed nothing. The same job holds up the login window of a full 27.3.1 now and then (the logo that stays), so we know where to look there.

**Too early is worse than too late.** The window manager asks the window server for the user's session, and if that isn't there yet, it tries again a second later. Started a tenth of a second too early, it cost Terminal exactly that second. It has to come after the session, the others before.

What is left, middle of five starts in turns, with other work on the Mac (load 6 to 10): Calculator 2.54 instead of 2.68 s, Terminal 2.84 instead of 2.88, Notes no better. That is too little and too noisy to be the default, so it waits behind a switch for a quiet Mac.

**Two more ideas that brought next to nothing.** A home folder in which each app has been open before: 0.15 s in Notes, nothing elsewhere. And asking for the user's session earlier: launchd has no services to give before 0.97 s after the start, and whoever asks before that gets no for an answer ever after, because its line to launchd dates from before launchd.
