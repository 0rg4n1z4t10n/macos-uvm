# One app out of all of macOS, from the window

29 December 2026, boot test 0.0.53 to 0.0.59.

What the Apple silicon notes 74 to 78 found by hand had to become one press of Start. The difficulty was that a disk prepared for single apps never shows its desktop again. So the app keeps two: the test user's disk as it is, and a copy of it that shares its blocks (`alone-4.img`), made when the first single app is started. If that copy can't be made, the app opens on the desktop and the log says so.

With the app's own program on an M5 Max, from the VM's start to the window in front, two other VMs at work beside it: TextEdit and System Settings 2.8 s, Terminal 3.1 s, Safari 3.5 s, Calculator 3.6 s, the whole desktop 4.0 s. One start each. The second disk takes 1.7 GB.

A test of ours failed for its own reason on the way: it wrote 700 MB in a session that was allowed 300, so the session ended it, as it should.
