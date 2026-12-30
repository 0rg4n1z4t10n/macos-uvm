# Mountain Lion, by its own installer

29 December 2026. All of OS X 10.8.5, an Intel system from 2013, runs on the M5 Max with its desktop, its Dock and a Terminal that answers. Its own installer put it there, inside a VM, in 434 s.

The installer said no five times, and each time for a reason of 2013:

1. **It stopped the machine.** `ApplePolicyControl`, a driver for Macs with two graphics cards, reads through an empty pointer when there is none. The recovery that runs the installer has to do without it, as the installed system does.
2. **"Repartition this disk", then "OS X cannot start up from this disk".** It wants a table with GUIDs, and Apple's small EFI partition in front of the volume, though nothing here ever reads it. Disk Utility's own command makes both.
3. **It stood still at 2 %, without a word.** `bless`, which writes the name of the recovery volume as a picture for the start menu, waited for the font service, and that ended itself again and again. Its program is one of the few that Apple keeps scrambled, and the key comes from the Mac's own controller. The VM had been given the key for its screens, not for the installer.
4. **"The file Mac OS X Base System 1 doesn't exist."** A part of the system is copied out of a second disk image. The installer attaches that itself and then looks under a name that only comes about when the volume is mounted by the desktop's helpers.
5. **It worked, and nobody was there.** The first start ended at a login window for a user that didn't exist. That one was ours: a shell script worked out a file's name before it had filled in the two words that the name is made of.

What found each of them was the same dull thing: a loop in the VM that says every 30 s which programs run and what the installer's log says last. The third had looked like a hang of the whole machine for two runs.

| Start, from the VM's start | first command | Dock | Terminal with a shell |
|---|---|---|---|
| 2, nothing translated yet | 5.9 s | 7.4 s | 8.6 s |
| 3 | 2.9 s | 4.3 s | 4.8 s |
| 4 | 2.9 s | 4.0 s | 4.5 s |

Load 9 to 14, with other VMs beside it. The picture is complete after 7.1 s in start 3.

## Lion, the same way

All of 10.7.5 (2012) took the same script without a further change: 220 s for the installer, then a user, a desktop and Terminal.

| Start, from the VM's start | first command | Dock | Terminal with a shell |
|---|---|---|---|
| 1, makes the user | 12.5 s | | |
| 2 | 6.5 s | 7.6 s | 9.0 s |
| 3 | 3.3 s | 4.4 s | 4.6 s |
| 4 | 3.5 s | 4.8 s | 5.1 s |

Load 7 to 14 as well. Start 3's picture after 10 s was looked at: menu bar, Dock and Terminal with its answer. In starts 3 and 4 the desktop is still fading in 5 s after the VM's start.
