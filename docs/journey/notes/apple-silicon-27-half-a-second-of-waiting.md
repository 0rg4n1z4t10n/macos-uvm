# Half a second that nobody worked in

27 December 2026, the owner's M5 Max on mains power, in a sandbox, load 2 to 5 of 18 processors. The power mode can't be read from there. macOS 26.7.2 on the Mac, 27.3.1's recovery in the VM.

Terminal's first picture took 1.6 s after the click. We expected the rest to be hard work. Most of what went that night was waiting.

**A step that was only our own order.** "The app is told to start" took 254 ms, at every start the same. The Mac waited until the guest was ready, asked it a question, then told it to start the app. Now a small program in the guest
waits for the window server and starts the app itself. The step was gone, and at first nothing got faster: Terminal took as much longer to open.

**The app was waiting too.** macOS keeps a list of all apps, and LaunchServices writes it anew in each VM, since nothing is left from the last one: 0.6 s. Terminal asks for it. We had tried to keep that list the day before and dropped it, as it
brought nothing. That was right then and wrong now. The app used to start after the list was done. We had also kept only one of its two files, and it takes both. With the list kept: 1250 in place of 1619 ms.

**Two waits on the Mac.** `open` takes 65 ms to start the program that shows the windows, and we waited for it to return. And each VM asked macOS for the size of the screen, 25 ms, which the app knows.

**What launchd does before its first service.** It runs a row of programs, one after the other. We ran them by hand and read what they say. "No SEP present on this device." "No Early Boot Accessories." One tests its own
mathematics for a certificate. One is a shell script that makes folders and starts one small program after another. The ones with nothing to do are left out now, and the folders are made by 40 lines of C. launchd: 344 → 279 ms.

**A processor that the VM doesn't know of.** When a VM touches a page of memory for the first time, it stops until the Mac hands the page over. Threads of the Mac that touch the pages early don't help, we had tried. The page is then in
the Mac's table and still not in the VM's. So we made one more processor in the same VM, without telling the kernel, and let it run five instructions in a circle: look at a page, go on to the next. It takes over 2 GB in 0.18 s while the kernel starts. 45 ms.

**Checking what we wrote ourselves.** 7% of the kernel's time went into checksums: each page of a signed file is compared when it's first read. We write that disk, and the guest can't change it. The check is off, with a switch to put it
back. The first search for the function found nothing, because in Apple's kernel the compiler had moved its panic text into a function of its own. 30 ms.

**What brought nothing:** processors that never sleep, six or eight of them, one set of keys for all programs. And one that should have worked: Terminal waits for services that macOS only starts once somebody asks. We started six of them
early, saw them come up 0.3 to 0.5 s sooner, and the picture came 10 ms sooner at most. Terminal's own main thread has 0.45 s of work of its own, and the services fit into that anyway.

| Ten starts each, in turns, ms | Boot test 0.0.32 | 0.0.33 |
|---|---|---|
| From the click to Terminal's first picture | 1690 | **1149** |

**A mistake on the way:** our window program, started in a session that may not open windows, ended with one of macOS's crash reports, and it came up on the owner's screen at night. AppKit does that by itself. Our program now looks first
whether it can reach the window server.

**What we take from it:** a wait can hide behind another. When a step is gone and nothing gets faster, look at what the next one is waiting for, and try again what didn't work before.

**Not proven yet:** the gain in the app itself, outside the sandbox, where the old way was already 0.25 s faster. Other Macs.
