# One app and a login

2026-12-28, Apple silicon, macOS 27.3.1 in full

We wanted a single app out of all of macOS, without waiting for the desktop. In Recovery that had meant: window server, app, done. So we switched the login window off. The window server ran, Calculator ran, and it made its window. The window never reached the screen.

The window server's log said why: "we don't have a LS session yet". A login is more than a password. It makes a session that the window server and the register of apps both know, and only a program in such a session can be in front. We taught a helper of ours to speak as the login window does, and the window server accepted it. The windows stayed away. We gave that up and let Apple's login window do its work.

Then we took away what it brings along. Without Dock, menu bar parts and Finder the user was logged out within the second: "Failed to launch quorum of system applications". It turned out that only the Finder must be there.

Now Calculator stood alone on a black screen, but only after 6 seconds, and we looked for the brake in the wrong places. Not the memory, not the disk, not busy processors. In a VM that had settled the same app opened in 0.28 seconds. What was left was the crowd: about 450 services start for a user within a second. We switched off all but 27, in launchd's own list, and the window was there after 3.6 seconds, with no file of the system changed.

Two small things remained. The login waits until its progress bar has run to the end, so we end the bar. And a program that's started bare doesn't hear that it was opened. Terminal then sits there without a window. Apple's own `open` tells it.

Terminal now stands there 3.1 seconds after the VM's start, Calculator after 3.35, Safari after 3.85. Then we asked for three apps that we hadn't thought of before. Chess set up its board after 4 seconds.
