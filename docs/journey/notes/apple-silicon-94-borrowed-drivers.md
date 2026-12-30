# Borrowed drivers

*30 December 2026, for macOS Boot Test 0.0.67*

No Recovery of macOS 11 can draw with a VM's graphics card. From 11.4 on a file is missing that lies in the full system. Before 11.4 the driver itself is missing: Apple took its last part out of the fourth beta of 11.3, on purpose, and put it back in 11.4. On 28 December 11.4's drivers had drawn Terminal under 11.0.1, 11.2.3 and 11.3, in test VMs only, because it mixes two releases. Pedro decided: on by default, documented, and with a switch.

Most of the work since then was not the drawing but everything around it. What does a start look like that has another release in it? It says so, in the first lines of its log and in its name in every table: `11.3+graphics-11.4`. What does "off" mean? Not a different setting on the same disk, but another folder, in which no file of another system ever was.

The two libraries that Metal needs come out of a library cache of 2.3 GB, of which our program reads 5 MB. For the releases that Apple only offers as whole updates, a Linux machine now works out once which pieces of the 11 GB hold those 5 MB: 52 of them, 77 MB. It then takes the libraries out again from those pieces alone, and compares. The checksums of the finished files are in our list, and a Mac that makes anything else stops with an error.

A default needs a proof on a real Mac. Four releases have one. For the others the app's own tests now start each release with and without the drivers, in turns, look at every app and keep the pictures, with nobody watching.
