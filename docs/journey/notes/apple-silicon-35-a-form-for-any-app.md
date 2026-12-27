# A form for any app

27 December 2026

Pedro had asked twice not to build speed for single apps, and then had left a door open: "If you can translate Terminal's first boot cache to other applications, it may be a reasonable optimization." So we took Terminal's name out. Now the VM saves the
settings folder as it is 4 seconds after an app's first picture, whichever app that is, and only if nobody has touched the VM by then.

**It took four tries to measure it,** and three of them were our own fault. In the first, our copies were unpacked last, after the app had read its settings. In the second they came first and still nobody gained, not even Terminal, which we knew must. That was
the useful part: a test that shows nothing for the one case with a known answer is broken. The file that we changed wasn't the one that the VM used. Each app had several, from different builds, and we had picked the wrong one, and then picked the wrong one
again by its date. The fourth try took the name from the VM's own report.

**Then the answer was clear.** Terminal: 757 ms instead of 1064 on 27.3.1, 0.2 to 0.5 s less on the older versions. Disk Utility, Startup Disk, RepairAssistant, Web Browser, Safari: nothing. They do nothing special the first time, so there is nothing to save.

**One more try:** the whole library of the app instead of its settings. Web Browser found its sandbox ready and saved 30 ms. Safari's sandbox has more in it than macOS's own `tar` can read back, and the VM was left with half of one. That stays out.

So the general form exists, works, and is off, since only one app gains. It costs nothing to leave it there for the next app that does have a long first time.

**What helps an app that nobody has seen** came out beside it. Until now each app started with nothing the first time and left its files for the second. But most of what it leaves isn't about the app: it's the window server's drawing, macOS's services, its
libraries. So a new app now takes what the last app left. Web Browser's very first start went from 1.12 to 0.78 s, Terminal's from 1.79 to 1.09, and both are as fast as ever after. That is the answer to Pedro's question about apps we have never seen,
and it took eight lines.
