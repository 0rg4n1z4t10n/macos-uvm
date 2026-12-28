# Every check on, from 12 to 27

27 December 2026, on Pedro's M5 Max with macOS 26.7.2.

To be fast, our VM leaves out some of macOS's checks. Pedro allowed that on one condition: there has to be a switch that brings all of them back. The switch worked for 26 and 27, since this morning for 15, and not for 12, 13 and 14. There launchd looked at macOS's own services and called them foreign.

**A disk has to be called protected.** launchd trusts a service if its description lies on a protected disk. We tell the kernel that this is a restore system, because our disk is one, and in 12 to 14 such a system has no protected disks. macOS has a call to protect a single disk, and launchd itself uses it for another one. So our first program now makes that call for the start disk, just before it becomes launchd.

**The first try failed, for a reason of its own.** That program needs a compiler that only runs on a Mac. For a quick try we built it on Linux and put the Mac's mark on it. The VM died at once. In a program with that mark each address of a function carries a signature, and ours had none. Without the mark the program is slower but honest, and 12.6.1 opened Terminal with every check on, for the first time. So did 13.6.

**14.6.1 came further and still showed no app.** macOS ran, and Terminal opened when we started it by hand. The small program with which we start apps was ended by the kernel. It also asks for the app's crash report, and since macOS 14 a program needs a permission to do so. Apple's published source has the check, in one function with a clear name. One line more in our list of permissions, and 14.6.1 opened.

**The same afternoon solved Safari's crash on 14.6.1.** Its page helper had crashed forty times a second. macOS 14.6.1 notes in each program which disk it started from and which one holds the start files, and it ends the program if they are the same, because on a Mac they never are. In our VM they were. Now there's a second disk of a few kilobytes, and the pages show.

Now one switch turns every check on in all versions from 12 to 27 that we tried: 12.6.1, 13.6, 14.6.1, 15.6.1, 26.6.2 and 27.3.1.
