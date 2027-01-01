# 16. Five faults, one of them Apple's

30 December 2026, evening. Pedro let Boot Test 0.0.68 run through every macOS that fits on his disk. Of the Intel Recoveries four had something wrong, and hardly any of it was where it seemed to be.

**Installation Log in 10.15.1 crashed.** The crash report names a function that isn't there. A look into Apple's own files, on Linux: the app of 10.15.1, 10.15.2 and 10.15.3 calls it, and no library of these releases has it. In 10.14.6 a library has it, and from 10.15.4 on the app doesn't ask any more. So this app crashes on every Mac with these releases, and nobody at our side has to cure it.

**10.7.2 couldn't be made ready.** Its kernel is seven months older than the Ivy Bridge processors that we show to old releases, and it stops with "Unsupported CPU" before it can print a word. Apple's public source says so in one line that the kernel of 10.7.5 has and this one lacks. It gets a Sandy Bridge now.

**Safari in 10.14.1 had no window.** It was the first app of the list and began before macOS's window server did. Its log says so, in a line that many healthy programs print too.

**10.14.6 gave no answer once.** The kernel and our tests write to one and the same serial line, and now and then the kernel's message lands in the middle of ours. An older log, read again with this in mind, had lost two results that way, one of them a failure.

**10.14.1 and 10.14.6 don't switch off.** The kernel waits for somebody who took hold of the disk's top folder and never let go. By the time it waits, that program is long gone. So our virtual machine now reads that one count in the guest's memory all the time, and when it stays up for a second, it says what ran at the moment it rose. The answer comes with the next run.

What it teaches: half of what a test finds is about the test. And a log is worth more when it says what was going on at the moment something went wrong than at the moment somebody noticed.
