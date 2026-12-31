# The full system on Recovery's start

Recovery's kernel, our process 1 and the few jobs of Recovery that we keep, but the full system's volume as `/`. No login, no copy of an app. Tried with 27.3.1 only. A lab way so far: nothing in the app uses it.

1. The full system's disk is plugged in beside the base disk (`UVM_LAB_DISKS=DISK:ro`), its lists of trusted programs are named (`UVM_TRUST`), and the base disk takes writes that are thrown away (`WRITES`).
2. On the base disk lie `/usr/local/uvm/uvm-bind` (`guest/bind.c`) and, in `/usr/local/uvm/system`, `mount.sh`, `folders.sh`, `services-off.txt` (named `off.txt` in the lab), `launchd.plist` and the folder `LaunchDaemons`, both made once by `jobs.js`.
3. `BOOT_ARGS="serial=0 uvm.system=1 launchd_unsecure_cache=1"` turns it on. Process 1 runs `mount.sh`, calls `pivot_root`, runs `folders.sh`, tells the kernel to take the new root's shared libraries, and becomes the full system's own `launchd`.
4. `UVM_NOT_RECOVERY=1`: apps made with SwiftUI look for symbols by another name in Recovery and end. With `UVM_SYSTEM=1` our program doesn't start the containers' keeper a second time, which cost a second.

| Change | Why |
|---|---|
| `pivot_root` | links over Recovery's folders give other paths, and Apple's loader, sandbox rules and XPC all go by paths. Apple's first process does the same. The kernel allows it to process 1 with an entitlement, to a sealed volume |
| memory disks over `/private`, `/Library`, `/Users`, `/Applications`, `/usr/local`, `/opt` | the VM's writes. The data volume is mounted read-only first: its folders and the system's are one place to the kernel, so the memory disks have to lie on them |
| `/Library` and `/private` of the data volume a second time, the same way | what Apple puts on that volume and not on the system's: the libraries that `/System/Library` only links to (Audio MIDI Setup needs one), fonts, templates, and the records of the system's users, which are copied |
| the full system's `opendirectoryd` | programs ask it who a user is. Recovery's launchd list has none |
| `/usr`, `/sbin` and `/System/Library` a second time, with the kernel's own `nullfs` | what lies under a memory disk stays within reach, so a folder can be replaced by links and a few files of ours |
| `mount -P`, `fsck`, `tzinit`, `applekeystored`, `init_data_protection`, `BootCacheControl`, `cc_fips_test`, `aidearlyboot` do nothing | steps before launchd's services. The first is for volumes that aren't there. `fsck`, `tzinit` and `applekeystored` end with an error here, and then launchd stops the VM. The rest is left out in Recovery too |
| about 700 jobs, without what starts them unasked | apps find their helpers, and none runs before it's asked for. A file for each has to be there: launchd goes by the folder and takes only the contents from its list |
| `init_exclavekit` and `auearlyboot` do nothing | steps before launchd's services that took 0.05 and 0.06 s: an exclave core and accessories' firmware, neither in a VM |
| Recovery's `init_featureflags` | the full system's own step took 0.06 s |
| `kept.tar`, if it's there | caches that macOS makes at a first start, for any app: which app opens what (Launch Services), compiled shaders, icons, fonts. Without them each start makes them anew: Terminal's picture after 6.8 s, with them 3.8. No file means none is used |
| no `ReportCrash` | with it half of the VM's six processors wrote reports for the first seconds, about helpers that can't run in a VM. Calculator's window took 1.6 s with it and 0.9 to 1.1 s without. Take its two lines out of `services-off.txt` to have the reports again |
| no `kernelmanagerd` | it was asked for the icon of a disk and never answered. The icons' service waited for it, and every app whose icon wasn't kept yet waited for that, a dozen of them |
| no `loginwindow`, `logind`, `Dock`, `SystemUIServer`, `talagent`, `WindowManager`, `logd`, `diagnosticd`, `analyticsd` | not even on request: any program that asks for the login window started it, and it covers the whole screen, black. The next ones are the desktop's, and nobody reads the logs |
| no `AppSSODaemon`, `bluetoothd`, `FileProvider`, `findmylocateagent` | they ended with an error at every start, and launchd tried again every 10 s |
| `services-off.txt` | the first 69 services that one app out of the full system does without, and what's for the login window or shows windows of its own. With a second `MenuBarAgent` beside ours no menu opens. With Notification Center 40 widgets start |

## What it takes

27.3.1 on an M5 Max, one VM at a time, load 5, in turns, from the VM's start in seconds. The first command answers after 0.45 s, about 700 jobs are known.

| | window server ready | window | picture | starts |
|---|---|---|---|---|
| Calculator | 1.29 | 2.19 | 2.21 to 2.22 | 2 |
| Notes | 1.23 | 2.39 to 2.43 | 2.47 to 2.53 | 2 |
| Terminal | 1.23 to 1.27 | 2.64 to 2.82 | 2.66 to 2.85 | 3 |

The data volume's folders and the user records (the newest step) cost about 0.06 s of that.

In a user's session (below), 29 December: all 45 small jobs are done, twice in a row. Archive Utility unpacks into Downloads instead of beside the archive. What follows is the way without a session, as root.

Fourth round of all 57 apps in Applications and Utilities, 29 December: 46 open, draw and answer. Migration Assistant wasn't tried. Messages, Preview and QuickTime Player show no window, as after a login. Of the 45 small jobs that need no network and no account (`uvm-apps do OUT bundled.txt --direct`), 36 are done, in two rounds. The first gave 27, and ten more failed through the test itself: too old for some steps, looking for "test note" where macOS writes "Test note", and giving sandboxed apps a file without the right to it. Since then the tester hands the file over with an Apple event ("open documents"), which carries that right without `open`. Nine are left:

- Chess, Journal, Music and System Settings: as above.
- Safari: takes the file, shows its address and an empty page. So the right reaches Safari and probably not its web process; not looked into.
- Keychain Access: finds no "login" keychain, since nobody has logged in.
- Clock: opens with no cities, where a user's first start has Cupertino. Its window works.
- Podcasts: draws, under a dimmed window; the test doesn't find the "Home" that the picture shows.
- Script Editor: the script stands in the window and Run brings no result, cause unknown.

Two that pass have a flaw: Archive Utility unpacks, then says that Finder could not be opened, and Finder's list holds a second folder without a name. The other seven are in [broken.md](../../../docs/apple-silicon/broken.md).

How the crash reports were found: an app that starts 6 s later opens its window after 0.5 s instead of 1.6. `dtrace`, started by `folders.sh` before launchd, then showed what each processor did in every 0.2 s and what the app waited for, the pasteboard's service (0.6 s) and Apple events' (0.4 s). Both were only slow to start on busy processors.

## A user's session

With an empty file `/private/tmp/uvm/system/session`, `user.plist`, `tester.plist` and `uvm-session` beside the other files, a person called tester (501) is there from the start, without the login window. `uvm-session open 501 tester uvm-window` in place of `uvm-window` makes the session, and has to be the window server's first client. `uvm-session in 501 tester PROGRAM` waits for it and starts an app as that user. Entitlements: `guest/session-entitlements.plist`.

What works then: `open`, one app in front, keys and menus, all of a user's helpers, Safari with a local file, System Settings. It isn't a login: no password is checked. The login keychain's password is the user's name.

`/Users` is a disk of its own, made once by `home-disk.sh`; each VM gets a clone. A memory disk can't hold resource forks, and Script Editor couldn't save because of that. Mounting it takes 4 ms. Without such a disk `folders.sh` copies the user's template to a memory disk.

How it was found: `docs/journey/notes/apple-silicon-86-a-user-without-a-login.md`.

## The folders made once

`folders.sh` takes 0.35 s at each start. With an empty file `/usr/local/uvm/system/bake` and an empty disk of 8 GB beside it (a sparse file), it copies its result there: twelve APFS volumes, one for each place that it fills (`PLACES`), named UVMPlaces, UVMPlace2 and so on. It says "baked" in `/private/tmp/baked`. That is before launchd starts, so no state of a running system is on it. The host gives each VM a clone. A start that finds such a disk mounts the twelve volumes side by side and skips the rest.

Three things to know: a 4 GB disk takes only eight volumes. `mount.sh` has to pass over disks named UVM, or it takes this one for the system. `/private/var/run` stays a memory disk, because macOS empties it at each start when it lies on a disk, and with it goes the socket through which our first agent hands over to launchd's. The disk belongs to one build of macOS and one set of our files, so it's made again when either changes.

`UVM_SESSION_AHEAD=1` in front of `uvm-session open` starts seven services that every app asks in its first half second, beside each other and before the app does. Off for now: 0.14 s in Calculator, 0.04 in Terminal, nothing in Notes on a busy Mac ([note 89](../../../docs/journey/notes/apple-silicon-89-one-after-the-other.md)).

**All 69 apps, 31 December 2026:** each opened once with `uvm-boot-test quick`, in a VM of its own, and a picture of the screen taken 7 s later. 64 open their window, three want a file first, Messages and Wireless Diagnostics show nothing (docs/apple-silicon/broken.md). Safari lies on a disk image of its own under /System/Cryptexes/App; macOS shows it in /Applications by a list that this start doesn't read, so the start looks in both.
