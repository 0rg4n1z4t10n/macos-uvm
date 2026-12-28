# The whole macOS 27 starts

28 December 2026. Until now every VM of ours ran Apple's recovery system. Tonight all of macOS 27.3.1 started on Pedro's Mac, from a disk that we built: Apple's kernel, launchd, 179 processes, the login window, and a test user's session, drawn by the virtual graphics card. [What it took](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon/full-macos.md#2731-starts-what-it-took) has every change with its reason.

**What went wrong on the way, in order.**
1. *The kernel took the wrong volume for its root* and found no launchd. On a Mac, the boot program iBoot tells it which one. We start the kernel ourselves, so we have to say so.
2. *"could not authenticate personalized root hash!"* Apple signs the seal once more for each machine that installs macOS, and our VM never asked. A snapshot under another name or a broken seal didn't get past it. One changed jump does, and the kernel still compares each block with the seal.
3. *The system's libraries weren't there.* They come in an image of their own, whose attaching asks for the same signature. As plain files in the place where the image would appear, they're found.
4. *launchd stopped before its services*, because small volumes of a helper partition were missing. We made them. 540 MB as on a Mac is too small for `diskutil` to put four volumes on.
5. *Our own program was ended at its start:* it asks for rights that only Apple's programs may have. Its checksum in a list that the kernel gets at the start settles it.
6. *A black screen.* The window server ran, and waited for ever. A sample of its calls showed it asking the clock service, and the clock service was waiting for a clock that names itself after a network card. That VM had no network card. With one, the login window came.

The last is worth remembering: a Mac without any network card isn't something that macOS 27 expects, and it doesn't say so. Recovery has no clock service, so there it never showed.

**The first login.** macOS's own command for it wouldn't set up the automatic login ("error 22"; my guess is the missing secure element). The older file for it, `kcpassword`, still works. After that Setup Assistant greets the new user.

**The desktop.** Setup Assistant came back at every login, whatever we wrote into its own settings. The login window's log had the answer: it goes by a setting of its own, which Setup Assistant switches on again each time it is left unfinished. With that off, the Dock, Finder and Terminal are there.

On the way a fault of our own test showed. Each start gave the VM a new identity, so the user's folder filled with settings for a dozen different Macs.

**A crash that led us astray.** The program that draws icons crashed at nearly every login, with signs of damaged memory. That looked like the graphics card writing where it shouldn't. We took back our changes one after the other, then all together, then all processors but one: it crashed in each case. On a freshly made disk it didn't crash at all. The likely cause is dull: our tests cut the power in the middle of its first writes, and every copy of that disk had the same damaged file. The lesson is to make test disks from a VM that was shut down, never from one that was cut off.
