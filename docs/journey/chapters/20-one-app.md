# 20. One app out of all of macOS

28 December 23:00 to 30 December 01:10 UTC, macOS 27.3.1 on the owner's M5 Max. A recovery starts in a fraction of the time that the full system takes, and brings a handful of apps. The owner wants every app of macOS to open alone, and soon. Figures are *reports*. Notes: [71, 73, 74, 77, 78](../notes/apple-silicon-74-one-app-and-a-login.md), [82](../notes/apple-silicon-82-the-first-write.md), [85, 86, 89, 92](../notes/apple-silicon-85-the-full-system-inside-recovery.md).

## The full system, sooner

| Wait | What it was | Worth |
|---|---|---|
| Our agent answered after 2 s, though the system was awake after 0.6 | Since macOS 13 what lies in `/Library/LaunchDaemons` goes through the list of background items. Apple's own folder doesn't (inferred from the change) | First command 26.6.2 2.2 → 0.94 s, 15.6.1 2.4 → 0.88, 14.6.1 2.3 → 0.80, 13.6 2.7 → 0.63, three starts each |
| Two seconds in the login | A driver looks for a clock device that a VM lacks. Behind it stood a second wait of one second, for a network card | 27.3.1's Dock 5.0 → 3.8 s, desktop 6.8 → 5.8, eight starts each in turns |
| 141 ms for the first 4 KB written | The first write to a fresh copy of a disk, on a Mac without any VM too | 0.09 s, done ahead now |

The second one is the lesson of the day: with the first wait gone nothing got faster, and for a minute the figures seemed to say the opposite, because we read our own switch the wrong way round.

## Without a desktop

In a recovery a window server and an app are enough. In the full system Calculator then ran, made its window, and the window stayed away: "we don't have a LS session yet". A login isn't only a password. It makes a session that the window server and the register of apps both know.

So Apple's login window did its work, and what it brings along was taken away. Only the Finder has to stay, or the user is logged out at once. Some 450 services start for a user within a second; all but 27 are off in `launchd`'s own list. Terminal stood there after **3.1 s**, Calculator after 3.35, Safari after 3.85, and no file of the system had changed. Chess, which nobody had thought of before, after 4.

Two more holes were in the login itself: macOS keeps a password as the result of 158,730 rounds of arithmetic, and tries the empty one first. Our test user's password stands in the open in a script and guards a disk that is thrown away. With one round, and without a question for a company's settings, Terminal's window is there after 2.16 instead of 2.59 s.

**Grey buttons.** The app worked and looked as if another one were in front. We searched for a missing service, half the list at a time. There was one too many: a helper that draws accessibility windows starts late and is given the front.

## The full system on Recovery's start

The other way round is quicker: start Recovery's small system and put the full one in its place. It took ten steps, and seven of them made paths look right, one app at a time: links, a changed root for one program, better links. Then somebody asked how Apple does it. `pivot_root`, in the kernel's public source, puts another volume in the place of `/`, for process 1 alone. Process 1 is ours. It worked at the first try, 0.26 s after the start.

**46 of 57 apps opened, as root.** The rest had one thing in common: nobody was logged in. What Apple's login window calls is in its list of imports, and a program of ours makes the same calls: a session for the user, the window server's, "login done", a keychain. Chess showed no window until `applekeystored` ran, which we had silenced a day before because `launchd`'s first steps stopped at it.

With that, **all 45 small jobs pass** that the test asks of the apps, as an ordinary user. It isn't a login: no password is checked.

Seconds from the click to the first real picture, middle of five starts:

| | |
|---|---|
| Notes | 2.67 (2.65 to 2.74) |
| Calculator | 2.78 (2.69 to 2.96) |
| Terminal | 2.96 (2.93 to 3.19) |

What it took to get there: the crash reporter had filled half of all processors, because two helpers for Bluetooth and company sign-in ended with an error at each start. And 116 of the user's helpers wait for the keychain to open before they begin their day; it is opened now when the app's window is there.

**Two hold-ups behind each other.** Calculator waits 0.6 s of its first second for services that start only when somebody asks. Started ahead, they brought its window 0.4 s sooner and its picture not at all: the window server was busy compiling one effect for the graphics card. With that kept from the last start, Calculator took 2.54 s against 2.68 and Notes gained nothing. It stays behind a switch.

## In the app

Boot Test 0.0.53 to 0.0.59 made one press of it, and 0.0.64 has the quick way. On the first disks that the app made itself the picture was black: some job asks for the login window, which came, found nobody to log in, and lay down over the screen. Ten jobs are left out now. Calculator, Notes and Terminal show after 2.3 to 2.7 s.

## Open

- Preview and Chess show only their menu bar on such a disk, Safari not even that; the other 11 of 14 apps tried draw.
- 27.3.1 only. The way for single apps in full macOS 26 and older waits until January, at the owner's word.
