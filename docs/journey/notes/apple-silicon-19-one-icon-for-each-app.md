# One Dock icon for each app (26 December 2026)

**The problem.** A Mac's Dock has an entry for each program. All windows of the VM belonged to one program, the one that runs the VM. So Disk Utility, opened from the VM's Terminal, took over Terminal's
entry: its icon came, the name stayed, and the menu listed the windows of both.

**What a program can't do.** Neither a second icon nor a second menu for the same program exists. A name can be changed, but the Dock keeps the one from when the entry was made.

**The way out.** The program starts itself once more for each further app of the guest, out of a small app folder with that app's name. Everything about windows is the same code. The first program keeps the
connection to the guest and passes each line on to the one that it's about, and what the others say goes back the same way over a socket. The picture of the screen is an IOSurface. A program can hand
one to another through a Mach port, so nothing is copied, and each program cuts its own windows out of it.

**What had to be thought of.**

- The guest names an app for each line about an icon or a menu, and the Mac names it for each wish, since the app that a menu belongs to needn't be the front one.
- A Mac gives the front to another program only if the one that has it agrees. So when the guest's front app changes, the program in front yields to the other one.
- The name of the app comes from the guest and becomes the name of a folder on the Mac. Names with a slash and such are refused, and there are at most 16 of these programs.
- If such a program can't start, its windows show in the first one, as before.

Not run on a Mac when this was written.
