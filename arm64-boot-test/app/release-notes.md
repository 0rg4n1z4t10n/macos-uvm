A test app for Apple silicon Macs with macOS 15.4 or later. It isn't a release of uvm.

It starts macOS in a small virtual machine, times each stage up to the first command answered inside it, and can show apps from the
virtual machine in windows of the Mac: Terminal, Calculator, Disk Utility, recovery's Web Browser and Safari.

- **New since 0.0.68: the automatic tests no longer skip versions because of deleted files.** In the first long run 187 parts were left out for want of room.
  - macOS gives the room of deleted files back bit by bit. The test looked once, right after it had deleted a version, and then left out all the others within a minute. It waits up to five minutes now.
  - **Go On** tests the versions that the disk had no room for, also those of a run made with 0.0.68. Before, it took them for done.
  - A run that was stopped can leave one version's files. The next run deletes them, even when it starts anew. A deletion that fails is tried again and shows in the results.
  - The results have a part "Disk": how much was free, which versions stay and how large they are.
  - Rosetta's disk of a remote session, 11 GB, is deleted when the session ends or the next test run begins.
  - In Recovery the results name every program that ends by a fault while an app is open. Until now that came from a log that macOS 11's Recovery doesn't have.
  - When an app looks empty from inside the VM, the results hold a picture of the VM's real screen at that moment. With macOS 11's graphics drivers Terminal and Safari draw as the first app of a VM and look empty as a later one, and nobody knows yet whether the drawing fails or only our picture of it. "macOS 11 with and without its graphics drivers" takes about two minutes more for each version to find out which part of ours is behind it.
- **New since 0.0.67: macOS 11's drivers for the graphics card are off again until they've passed**, after the first results from a real Mac. The tick "On the graphics card" turns them on for all of macOS 11, `OLD_GRAPHICS=on` for a command.
  - 11.0.1 stopped with Disk Utility and Safari. Its kernel doesn't know a fault that newer chips report for a single program, and ended the whole virtual machine. Now only that program ends, and the results name it. The program's own fault isn't cured yet.
  - 11.3 and 11.3.1 didn't use the graphics card at all, though 0.0.67 said so: their list of devices had the card's interrupts wrong. **0.0.67's results for 11.3 and 11.3.1 "with graphics" are results of the plain screen.**
  - The automatic tests now ask for a proof that macOS draws on the graphics card, and an app without it fails.
  - When a virtual machine ends by itself, its log holds the kernel's own last words.
- **New since 0.0.66: macOS 11 can draw on the Mac's graphics card**, sharp on a fine screen. Its Recovery has no complete driver for a VM of its own.
  - **11.0.1 to 11.3.1 use macOS 11.4's graphics drivers for it**, so they aren't that macOS alone. 11.4 to 11.7.11 take three files from their own full system. The app says so at each start and in the test results.
  - The first start with these drivers downloads up to about 80 MB more and makes a new disk of about 2 GB. The files of starts without them stay beside it until you delete the version.
  - **Automatic Tests** has a button for the first eight, "11.0.1 to 11.3.1": with and without the drivers, every app, and both in turns against the clock.
- **New since 0.0.65:** only the Intel part. In an Intel VM with several processors a write across two pages of memory could land in the wrong place and damage what was there. Results of Intel versions from 0.0.62 to 0.0.65 may have failures from that. The Recovery of 10.14 has a keychain again.
- **New since 0.0.62:**
  - An app of the full macOS 27.3.1 can open on Recovery's start: pick Full, 27.3.1 and an app, and tick "Fast, on Recovery's start". The app then runs with its own files from the full system, but without the desktop and with few of macOS's services. In experiments on a real Mac Calculator, Notes and Terminal showed 2.3 to 2.7 s after the click, and TextEdit, Dictionary, Clock, Font Book, Stickies, Calendar, System Settings, Activity Monitor, Disk Utility, Automator and Weather drew their windows, Weather without data. Safari, Preview and Chess don't show a window yet. It needs the full 27.3.1 on the Mac, downloads nothing more, and takes about 0.1 GB.
  - Disk Utility of macOS 11 lists its disks. The list stayed empty.
  - The automatic tests no longer count these as faults: Safari under two paths, menus of apps that have only their own two, an error window with few colours, and Language Chooser of macOS 11, which waits for the installer.
  - The list of apps names those of a version before its download, taken from another release of the same macOS where that one isn't known.
  - Intel macOS: Safari passes in the Recoveries of 10.10.5 to 10.15.7. A fault in the translation of Intel programs is cured that could end any program of any old version by chance. All of 10.15 is installed by Apple's own installer now, on the disk layout of a real Mac, about 8 minutes once: 10.15.7 starts, shows its desktop, runs Calculator and Safari and shuts down. Its Terminal doesn't open yet. All of 10.14 goes the same way and is untried.
  - Also for Intel: 10.7.2 in the list, and full systems that come only out of updates shown apart.
- **New since 0.0.45:** a session of experiments may fill its folder with up to 256 GB instead of 128. From 90 % on the app ends what runs in the session, but keeps the session open, so that files can be deleted before the hard limit ends it. As before, 16 GB of the disk stay free, and from 90 % on nothing new is downloaded. The count is fair now: what copies share on the disk counts once. A session may now also ask Apple's signing service (gs.apple.com) for the ticket that a full macOS 26 needs in a VM. Such a request names the macOS version, the VM's kind of board and chip and a made-up number, nothing of your Mac. For the oldest releases it may ask Apple's recovery servers (osrecovery.apple.com, oscdn.apple.com).
- **New since 0.0.44:**
  - **macOS 11 is in the list:** Open in the VM > In Another macOS has 11.7.11, 11.3 and 11.0.1 now, with Terminal, Disk Utility and Safari from recovery. They draw with the processor, on a screen of 1920 by 1080 points, because macOS 11 has no complete driver for the VM's graphics card. Each needs about 1 to 1.6 GB from Apple's servers, once, and its kernel is put together on your Mac from Apple's own parts of the same version.
  - In the experiments on a real Mac, Terminal's first picture came after 1.0 to 1.1 s on all three from the second start on, Safari's window after 1.6 s.
  - **A VM ends at once** when it's stopped, about 0.2 s, on every version.
  - The first window of an app is prepared while the VM still starts.
  - Scrolling no longer freezes macOS 11 and 12: a fault in Apple's library that hands out work, which Apple itself fixed in macOS 13, is fixed in the VM's copy.
  - A session of experiments keeps the Mac awake on battery too, down to 20 %, opens in a folder that is already full, and says afterwards if the Mac slept.
  - What doesn't work yet: Safari on 11.7.11 and 12.0.1 opens its window but shows no page.
- **New since 0.0.39:**
  - **Open in the VM > In Another macOS** opens Terminal, Disk Utility and the browser of recovery in eleven more versions, from macOS 12.0.1 to 27.0, each with its own kernel, libraries and apps. The browser is Web Browser from macOS 26 on and Safari before.
  - **Web Browser opens about 2 s sooner**, and so does every app that macOS runs in a sandbox.
  - An app that never ran in the VM before starts with what another app left for it, so its first start is faster too.
  - With every protection on (`UVM_VMM_SECURE=1`) every version from macOS 12 on opens apps, those in a sandbox included.
  - A VM ends with the program that started it, also when that one is ended by force.
  - **Every app opens sooner once more**, in every version from macOS 12 on: macOS translated the sandbox rules of each app and of about twenty services anew at every start. The translations are kept now. On a real Mac with 27.3.1, Web Browser's first picture came after 0.70 s instead of 0.81, Startup Disk's after 0.67 instead of 0.77.
  - Safari opens again. In 0.0.42 it ended in its first seconds in about half of the starts, on a Mac whose macOS is older than the VM's.
  - Those translations are kept also when you use the app right away. In 0.0.42 they were kept only if nobody clicked or typed in the first four seconds of an app's first start.
  - The browser of macOS 14.6.1 shows pages. Until 0.0.43 the program that draws them ended itself again and again.
  - macOS's files are read ahead without a copy, so apps open a little sooner still, in every version.
- **New since 0.0.31:**
  - **Every start is faster.** The kernel no longer makes calls out of the VM that nobody can answer, two for each signed pointer in macOS's libraries. In the experiments on a real Mac, Terminal's first picture came 1.7 s after the click instead of 2.3 s, and the first command was answered after 0.10 s instead of 0.13 s.
  - Each program in the VM has its own keys for return addresses again, as on a real Mac. It costs no time any more.
  - **Compare Ways to Start Terminal** has the start with those calls as one of its four ways.
- **New since 0.0.30:**
  - **Apps open much faster from their second start on.** In the experiments on a real Mac, Terminal's first picture came 2.3 to 2.4 s after the click, instead of 4.2 to 4.3 s. The first start of each app after this update is still slow, since it makes what the later ones use.
  - Three things are kept on this Mac for that: the graphics programs compiled for the VM, those compiled for this Mac's own card, and a list of what a start reads from macOS's disk (about 10 MB for each app). Nothing of what you do in the VM is in them. Remove Files deletes them too.
  - The graphics card runs in our own process again. Title bars and menus have their colors, but what lies behind a window doesn't shine through any more.
  - The kernel reads a shorter list of drivers, and three of macOS's small tasks at its start are left out or run beside the others.
  - The program behind an app's window can no longer run a VM, and sessions of experiments have no limit on the number of VMs. Memory, disk, programs and time still have theirs.
  - From the next update on, the VM's system disk stays as it is unless it really changed. This update makes it anew once more, about 20 s.
- **New since 0.0.29:**
  - Experiments on This Mac: programs in the sandbox can ask the Mac's devices only for what the graphics card needs, by name. Before, the serial numbers of the disk and the battery and the Bluetooth address could be read on a real Mac, so the app rightly opened nothing.
  - If only such a number can still be read, the app says which kind and asks before it opens a session.
  - A session of experiments keeps the Mac awake while it has power, and with windows its display too.
  - The version is in the name of the download, of the disk image and in the window's title.
- **New since 0.0.28:**
  - **Open in the VM > Compare Ways to Start Terminal** starts Terminal 30 times in five ways, in turns, and gives the median, lowest and highest time from the click to the picture for each. Two more starts are watched closely, to see what Terminal waits for.
  - An app starts as soon as the VM's window server is there. Two helpers that asked for it before are gone.
  - The first start after an update no longer makes the VM's system disk anew, unless that disk itself changed. This update still does, once.
  - The report has all that the app in the VM printed.
  - **Remote > Experiments on This Mac…**: with your start, programs of ours can run on this Mac in a sandbox, to time new versions. README.md says what they can and can't do. Off until you start it.
- **New since 0.0.27:**
  - Every line of the log has the time to the millisecond and the milliseconds since your click. At the first real picture the log lists each step from the click on and the total, and also counts from the start of macOS Boot Test itself.
  - What was made anew at every start is made once, until something that it depends on changes: the disk with our programs and Calculator, the kernel's file and the app folders. The first start after an update still makes them.
  - The VM's own menu bar in the whole screen opens its menus.
  - A covered window has its own picture, from the VM, without the window in front of it or its shadow.
  - New tabs, and changing tabs, keep the window and its full screen, also when their sizes differ a little.
  - Each app of the VM has an icon of its own in the Mac's Dock, with its name, menu and windows, also one that is opened from Terminal.
  - macOS itself starts the small program behind each of these icons, so the icon bounces as for any app that starts, until the first window is there. The first one comes before the VM.
  - The whole screen has an icon of its own, "macOS VM". The apps' icons go while it shows.
- **New since 0.0.26:**
  - Every key goes to the VM's window first, so no menu entry can take an arrow key from it.
  - Cmd+`, and a window picked in Mission Control, bring that window to the front in the VM too.
  - The VM's own menu bar in the whole screen should open its menus.
  - Changing tabs keeps the window, also in full screen. In full screen a window that the app makes smaller keeps its real size, in the middle, and other windows keep their own picture.
  - The Dock shows an icon from the first moment, which bounces until the first window is there. The whole screen has macOS's own blank icon.
  - Calculator's symbols are in the right place.
  - A remote session no longer copies this Mac's parts for the App Store and iOS apps and deletes that copy, about 7 GB. A VM that ended by itself brings its last words into the next one.
- **Older changes** are in the history of this file.
- **Downloads:** nothing for the report and recovery's apps if the files of 0.0.7 or later are still there, else about 1.7 GB. Safari and Calculator download 2.5 GB more,
  once, and each version under In Another macOS about 1 to 1.6 GB, once.
- **Disk:** about 5.5 GB in `~/Library/Caches/macos-uvm-boot-test`, and 7.9 GB more with Safari or Calculator, which need 20 GB free while their disks are
  made. Each other version of macOS takes about 4 to 6 GB. Remove Files deletes all of it.
- **Network:** the virtual machine goes online through this Mac's connection, but can't reach this Mac or other devices in its network. The report opens captive.apple.com and www.apple.com, Safari
  www.apple.com.
- **Time:** Test Drawing takes about 2 minutes, Time Starts at most 12, after the download. An app ends when you quit it, or after 20 minutes.

The disk image contains no Apple files. Its README.md has the details and the optional signing step.
