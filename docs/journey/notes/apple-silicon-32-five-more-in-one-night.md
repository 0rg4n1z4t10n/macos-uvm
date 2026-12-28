# Five more in one night

27 December 2026

At half past four in the morning Pedro set the goal for the night: "You should try to open Terminal on the recovery environment of macOS 12 through 27 tonight. That's a simple enough application and one that you are very familiar with."
Until then our windows had only ever opened on 27.3.1.

**First we had no disks.** The app opens Apple's image with `hdiutil`, and the sandbox around our experiments forbids that, rightly. So we let a VM do it: 27.3.1 mounts the older system by itself as soon as it sees the disk, a small tool of ours reads
what has to change, and the new disk comes back out, 21 seconds later.

**Then 14.6.1 started, and Terminal hung.** Everything was there, launchd, the window server, Terminal, and nothing moved. We listened to every sleep in the kernel for 14 seconds, 27,000 of them, and kept the last one of each thread. One had gone to
sleep in a function called `lookupMemoryRegion` and never came back. It waited for a region with the odd name `PurpleGfxMem`, memory for the display's own pictures. Apple's boot loader enters it in the device tree. Our loader had filled in every other
address there and left this one empty, because 27 doesn't ask for it.

With 128 MB behind that entry, Terminal stood there in the old look, 1.9 s after the click. Then 15.6.1, 13.6 and 12.6.1, each at the first try.

**26.6.2 took one more step**, because of us. We tell the apps that this isn't recovery, so that windows get their yellow button. In 26 an app believes that, looks for Spotlight when it writes a window's title, and dies because recovery has none. Now 12 to
26 hear the truth.

**What we had wrong on the way:** we first wrote that 26 doesn't need the display's memory either. That was a guess from 27, and the first start of 26 hung in the same place.

**Not known then:** why 12.6.1 waits five seconds before its window (note 34 has the answer), and the other six versions (they came the same night).
