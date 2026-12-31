# 17. The disk without a name

31 December 2026. The third run of the automatic tests came back with 268 Recoveries. All 24 builds of 10.14 refused to switch off, and no other release did.

**The trap that was set the day before had caught something.** Our virtual machine watches one number in the guest's memory, the count of those who hold on to the disk's top folder. In each of the 24 logs it went up three to four seconds after the start and never came down, and in each of them the same program was running at that moment: `kextd`, which loads drivers.

**It wasn't `kextd`.** Its source is public and does nothing of the kind. But it also hands drivers their settings files, and a driver's answer to that runs in `kextd`'s name. So we let a program walk through every way through Apple's drivers that takes hold of a folder, and asked for a way out that doesn't let go again. The power driver has one. It wants to know what kind of disk the Mac started from, looks the disk up by its name, and if there is no disk of that name, it goes home and forgets the folder in its hand.

**Why was there no such disk?** Because of us. Recovery's disk stays read-only here, and a disk gets its name when it is mounted a second time, as a disk that can be written. Ours was still called what the kernel calls it before anything has a name: `root_device`. In 10.15 we do mount it again, and there it switches off. In 10.13 that driver isn't started at all.

The cure is one line, a mount that changes nothing but the name.

**Five builds of 10.13.2 and 10.13.3 drew no window**, said the table. The logs said something else: the kernel had panicked, each time somewhere else, always over memory that nobody should have written to, and always soon after the same small driver began, one that collects power figures. Its file is a different one in 10.13.6, where nothing happens. We leave it out in those two releases. Our explanation, that it counts one core per chip and finds four chips, stayed a guess: the virtual machine with all four on one chip didn't start.

**Two single crashes among all the app starts**, Safari once and Terminal once, left nothing behind that says where. Recovery writes its crash reports to a disk that can't be written. The tests' program now listens itself, and notes the place, the registers and the callers before macOS goes on as usual.

What it teaches: a name that nobody asks for is asked for by somebody. And "no window" was a panic: a test that reads the screen should read the log too.
