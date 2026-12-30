# The black window

*30 December 2026, macOS Boot Test after 0.0.62*

Calculator out of the full macOS 27.3.1 opened on Recovery's quick start, said so, and nothing was to be seen. The first reason was ours: the program that waits for the first window asked from outside the user's session. The window server answers only within one, so it got no list, and the app closed the VM after five seconds.

With that cured the picture was still black. The list of what ran in the VM showed `loginwindow`. We hand launchd some 700 jobs of the full system, none started before it's asked for, and some program does ask for the login window. It came, found nobody to log in, and lay down over the screen.

Ten jobs are left out now. Calculator, Notes and Terminal show 2.3 to 2.7 s after the click, as the full system's own programs, without the full system ever having started.
