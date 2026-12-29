# A user's session without a login

29 December 2026, macOS 27.3.1, the full system on Recovery's start.

So far every app ran as root, in the system's own session. 46 of 57 apps opened, but a group of faults had one thing in common: nobody was logged in. `open` found no domain, Safari's web process no file, System Settings ended by itself.

**First tries.** `launchctl bootstrap gui/501` answers "Domain does not support specified action". `_vprocmgr_init`, which older login windows used, is an empty shell today. launchd's own words led on: "Domain cannot be converted into a user login". It has a kind of domain called loginwindow, and only that one can become a user's.

**What the login window calls.** Its list of imports has `load_launchd_jobs_at_loginwindow_prompt` and `create_and_switch_to_per_session_launchd`. The first makes the domain, the second turns it into `gui/501`. It took a kernel session with graphics before, and three finds:

- launchd takes the user from the caller's effective id, not from the name.
- The session ends when its maker ends, or becomes another program. So the maker stays and starts a child.
- With flag 2 nothing starts unasked. A user has some 450 helpers.

The whole step takes a few milliseconds.

**The agents had to move.** Our launchd list kept the user's helpers among the system's. An app of a user then met a sandbox helper that belongs to root, and ended with "Incoming message euid:501 does not match secinitd uid:0". Our `uvm-why`, which starts a program and says where it falls, showed the sentence. Now each helper is where Apple puts it.

**The window server.** Calculator ran, and no window came. The window server knows one session, the system's. `SLSessionOwnerCreateNewSessionWithAuditSessionID` hands that one over. The app then waited for `talagentd`, which reopens windows after a login and itself waits for the login window; without it the window came. All apps looked asleep, though, because none could be in front. `dtrace` showed the window server asking Launch Services about session 100000, the old one: it remembers the session of whoever connects first, and that was our own window program. Now the session is made before it.

**Logged in.** `kCGSessionLoginDoneKey` stayed 0 until `SLSSetLoginwindowConnection` and `SLSSetLoginName`, two more names from the login window's imports. Since then macOS says: user 501, tester, login done.

**The keys.** Five apps still didn't do their job. Chess showed no window, Journal a wheel that turned for ever, Music and Podcasts stayed dark. `sample`, Apple's own tool, said where Chess waits: for Game Center's helper. launchd had started that one 33 times, and each time it left with 255. `dtrace` showed its last question before it leaves: `MKBDeviceUnlockedSinceBoot`, has this Mac been unlocked since it started? A Mac without a security processor, like our VM, keeps such keys in a program, `applekeystored`. That was one of the programs that we had silenced on the way, because launchd's first steps stopped at it. As one of launchd's services it runs fine. With it, and with the login keychain opened by `SecKeychainLogin` as a login does it, all four work.

The lesson: we had switched it off for one symptom and had forgotten what it's for. Nothing complained about it by name, for a day.

**A real disk for the user.** Two apps were left. Archive Utility couldn't write to the user's Downloads: our script had called `chown` where it couldn't find it. Script Editor said that its draft couldn't be saved. `dtrace` on Apple's file calls gave the reason, -1407: the file system has no resource forks. The user's folder was on a memory disk, and those can't hold any. On a small APFS disk it works. The host makes the disk once and gives each VM a clone, and mounting takes 4 ms, less than copying the template did.

**Fast again.** The apps worked, but Calculator's window took 3 s from the app's start, against 1 s for root. What it took to get back to 1.1 s, in the order of finding:

- launchd used more than half a processor all the time. Its log said why: the sound service had asked for a Bluetooth helper 2,711 times in a minute. Bluetooth is off, so the sound service's Bluetooth part stays out now.
- The crash reporter used a whole processor. It was off on our list, but launchd's log says "Ignoring disabled state because DisableAllowed=false". Now its file is gone from the folder. What had crashed: our own menu bar job, which belongs to root, and three system services that found no sandbox helper. 14 services have a job for the system and one for each user, in files of the same name, and our script had deleted both.
- The app had no more say over the processors than any helper. It starts now as Launch Services starts an app in front.
- Still 2 to 3 s. With twelve processors instead of six it was one second less, so something was filling them. launchd's log showed 116 of the user's helpers starting by themselves, 20 of them within 25 ms. That was the moment when the keychain was opened: Siri, HomeKit, Messages and others wait for "first unlock" to begin their day. The keychain is opened now when the app's window is there, or after 5 s. Until then it's there but locked, and it's empty anyway.

The helpers all run, only later. We had looked at what is slow for an hour; the answer was in who starts, and when.

What it isn't: a login. No password is checked. The keychain's password is the user's name, since the VM is thrown away with everything in it.

**The folders made once.** Laying out macOS's folders took 0.35 s of each start, always with the same result. Now one start copies them to a small disk before launchd begins, and later VMs get a clone and only mount it. The first try hung: everything ran, but no session opened. The agent, our program in the VM, first runs beside process 1 and then hands over to one that launchd starts. It does that through a file in `/private/var/run`, and the file was gone, most likely because macOS empties that folder at each start when it lies on a disk. In memory, as before, it stays. So the old agent went on serving, and nothing it starts can reach launchd's services. With that folder in memory again, Notes, Calculator and Terminal show their first picture 0.4 s earlier: 2.7 to 3.0 s after the click.
