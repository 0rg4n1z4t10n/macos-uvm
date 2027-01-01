# All of macOS on Apple silicon, from 27 down: the plan

28 December 2026. The plan, and at its end [what the first full system took](#2731-starts-what-it-took): 27.3.1 starts on Pedro's Mac from a disk that we built, and answers commands. The plan follows the first tries with Intel guests. The rule for it is Pedro's: **start the system almost unchanged, and give each change its reason.** A trimmed, fast form comes later.

**[M]** measured on Pedro's Mac with recovery, **[L]** read in Apple's images, **[O]** published by others, **[G]** guess.

**In short:** build a 27.3.1 disk ourselves, with Apple's own tools inside our VM, and start it with our monitor. It needs no change to Pedro's Mac and no step of his. Apple's framework could install 27.3.1 there too, since the Mac has the part that the image asks for.
But it can't run in our sandbox, so it would be a step of Pedro's. It stays the yardstick, if our own disk doesn't start.
[Ambrosia](https://github.com/steelbrain/ambrosia) already starts disks that Apple installed, 12.6 to 27.2.1, up to remote login **[O]**, so the way is open.

## What a full 27.3.1 needs beyond recovery

| | Today, with recovery | A full system | Change of ours, and why |
|---|---|---|---|
| **Start disk** | One read-only volume. One branch of the kernel is skipped, because we write that disk anew [M] | System, Preboot, Recovery and Data in one container. System is a snapshot with Apple's seal | None, if the seal equals Apple's: we hand over the seal's hash and take the skipped branch back |
| **Kernel and trust lists** | From the restore image | The same files, in Preboot | None. First from the image as today, later from Preboot, so that an update inside the VM works |
| **Data volume** | Empty, in memory, made by our first program | Lasts, and joined with System by fixed links | None. Each VM gets a copy that shares its blocks with the first |
| **Cryptexes** | Recovery has its libraries inside | Two more images with the library cache and Safari, which the kernel or a service attaches early [G] | None expected. We've had both volumes in place for Safari already [M] |
| **Set-up without a login** | Not there | Setup Assistant waits for a person | Three files on the Data volume before the first start: "set-up done", one user, and our service. It's what an administrator could do, and it changes no program |
| **Secure element** | The VM's key store driver with our AES device. Its storage for keys answers "nothing stored" after 50 ms [M] | The same driver; a user's keys must open again at the next start | The storage becomes a real one, a small file per VM. That's *less* of a change than today [G] |
| **Settings store** | Read only | The system writes to it | A file per VM |
| **Process 1** | Our program, then Apple's launchd | Apple's launchd from the start | None. Our agent becomes an ordinary service |

**Services.** 14.6.1 has 398 services, of which 66 start by themselves [L]. Some look for Bluetooth, Wi-Fi or a fingerprint reader. Apple's own VMs run the same list without them, so all stay on.
The ones to watch wait for keys: `keybagd`, `usermanagerd`, `AppleCredentialManagerDaemon`, `mobileactivationd`. In recovery such a wait kept every app in a sandbox from opening [M].

**What stays out:** FileVault, Touch ID, Apple Pay and anything else that asks a real secure element. Probably signing in with an Apple ID too [G].

## Two ways to get the disk

| | A. Apple's framework installs it | B. We build it |
|---|---|---|
| How | Virtualization.framework restores Apple's image on the Mac, once | Our VM starts Apple's own restore disk (384 MB, not encrypted) and uses the tools on it as root: `newfs_apfs`, `asr`, `mtree`, `apfs_sealvolume` are all there, in 27.3.1, 26.6.2 and 14.6.1 [L] |
| Works for | 12 and later. The images of 11 have no part for a VM [L] | All |
| **On Pedro's Mac, 26.7.2** | A 27 guest is allowed. The image asks for macOS 13 or later and for **MobileDevice 1853 or later** [L], a part of macOS that Xcode 27 or Apple's "Device Support" package brings. The Mac has 1860.49.2 [M], so nothing has to be added | No change |
| **In our sandbox** | No. It has to talk to services of macOS that our rules refuse, the installer's among them, and our program is signed for the Hypervisor framework only. Read in our rules, not tried | Yes, like every VM of ours |
| Good | Apple's layout, seal and Preboot. A failure can then only be ours | Repeatable, and what the product needs |
| Bad | A step of Pedro's own (below) | We must get the layout right |

**B first, with 27.3.1.** The largest part can be proved without A: the system volume in Apple's image has **no seal** [L]. The installer makes it from a list (79 MB) in the image, and the result has to equal the hash that Apple signs. If ours does, that volume is right to the last byte.
What stays open is the rest: Preboot, the Data volume and how they're tied together. Apple's own installer program is on the restore disk too (`restored_external`) and shows the steps by its log.

**A as the yardstick, only if B's disk doesn't start: the same 27.3.1, installed by the boot test app.** Outside of the sandbox, with a second right in its signature (`com.apple.security.virtualization`, which any developer may use). Pedro would see one button and a question before it: 25.7 GB from Apple, 17 GB for the disk, no
password, no change to the Mac. Then a bar for the download and one for the installation, and "done". The download takes 35 minutes at 100 Mbit/s, the installation 10 to 20 minutes [G]. The Mac stays usable; only our own experiments wait.

**What Ambrosia does and we'd do differently.** It is firmware for a changed QEMU, in Rust, under GPL-2.0-or-later or LGPL-3.0-or-later. It takes Apple's place between the disk and the kernel: reads Preboot, fills in the device tree, unpacks the kernel. We do the same in the monitor, with a kernel prepared once (0.4 ms instead of
unpacking at each start), build the disk ourselves, give each program its own keys for return addresses where it shares all, and have the Mac's graphics card, without which it shows no desktop. From its published notes, to keep in mind: the node `avp-sealed-registers` must stay for 27, and from macOS 15 on Data counts as encrypted.

## Room and download

| Release | Whole image | Parts for a VM (B) | Disk, about |
|---|---|---|---|
| 27.3.1 | 25.7 GB | 13.8 GB | 17 GB |
| 26.6.2 | 19.8 GB | 16.6 GB | 20 GB |
| 15.6.1 | 16.8 GB | 14.5 GB | 18 GB |
| 14.6.1 | 14.8 GB | 13.6 GB | 16 GB |
| 13.6 | 12.9 GB | 12.0 GB | 14 GB |
| 12.6.1 | 14.1 GB | 12.6 GB | 16 GB |
| 11.7.11 | 11.5 GB, an update | about 7.5 GB, by the Intel figures | about 18 GB, likewise |

From Apple's own lists in the images [L]; disk means before the VM writes anything. 27 keeps its libraries for Intel programs in a part of their own (6.5 GB), which B leaves out at first.

**The test folder on Pedro's Mac** could hold 128 GB when this was planned (192 since boot test 0.0.46) and had about 105. B needs 17 GB for the disk, and 11 more while the system's image lies beside it. So either 5 GB go first, or the image is read straight from Apple's server while it's copied, which our reader does for 11's images already and would have to learn for 27's
encrypted form. A needs 43 GB for a while. Nothing is deleted for this yet. After each release its disk goes before the next one comes; its settings, logs and checksums stay.

What could go, 101 GB of tries, all of which can be made or fetched from Apple again [M]:

| | GB |
|---|---|
| Three disks of 11.x with the full library cache, not needed since two small files do its work | 12 |
| Library caches and drivers taken out of full 11.0.1, 11.2.3 and 11.3 | 6.6 |
| Big Sur's downloads | 7.2 |
| Plain screens of 11.0.1, 11.7.11 and 12 | 14 |
| 27.3.1: two disks and two with an app's kept data | 15.5 |
| One disk each of 26.6.2, 26.0, 27.0, 15.6.1, 15.0, 14.6.1, 14.0, 13.6, 13.0, 12.6.1 | 24 |
| The rest: more of 11.3 and 12.0.1 | about 22 |

The first two lines are enough for B. The debug kits beside them are Pedro's and stay.

## On the way down

- **26 to 15:** the libraries for Intel programs are in the same image, so 4 GB more. The images are encrypted; Apple's public key service gives the key, as for 27 today [M].
- **From 15 on** the system insists that the Data volume is encrypted, unless it's told that there's no secure element [O]. B has to follow that.
- **14 and 13:** plain images. Up to 14.0 all programs share their pointer keys. **12:** the libraries lie on the system volume, no cryptexes.
- **11:** with the kernel that we join ourselves. Drawing with the graphics chip on 11.0.1 to 11.3.1 uses 11.4's drivers, with a switch; by Pedro's decision of 30 December on by default, once a release has passed its tests with them (graphics-before-11.4.md).

Order: 27.3.1, 26.6.2, 15.6.1, 14.6.1, 13.6, 12.6.1, 11.7.11, then the first build of each.

## The first three tries on the Mac

1. **Build the system volume.** 27.3.1's restore disk in our VM, the system's image beside it, a new disk to write on. Copy, seal, compare the hash with Apple's. *Asks:* do Apple's tools work without Apple's installer around them?
   **Passed [M].** Apple's encrypted system part (11.3 GB) opens to a disk of 14.4 GB with one unsealed volume, so nothing has to be copied: a copy of the file, made 20 GB, is sealed in place. `mtree` sets the times from Apple's list in 10 s, `apfs_sealvolume` seals it in 47 s and finds Apple's signed hash.
   Then it mounts as sealed. With one byte added to one file it refuses, as it should.
2. **Start it.** Our loader hands over the kernel, the trust lists and the seal's hash; Data is new and nearly empty. No window, everything written to the console. *Passes* when the system volume mounts with its seal, launchd starts and a service of the full system answers.
3. **First command, then the desktop.** The three files on the Data volume, our agent as a service, a command's answer; then the login window or, with automatic login, the Finder. *Counts:* time from the start to the first answer, and which services wait for more than a second.

If 2 fails at the disk, the yardstick (A, the same 27.3.1) comes in between.

## Sources

Apple's restore images, by names and sizes (`compat/arm64/restore_facts.py`); our notes on [Apple's start of a VM, the published ways round it and process 1](https://github.com/0rg4n1z4t10n/macos-uvm/tree/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon); [all of macOS on Intel](../full-macos.md); Ambrosia's documents; reports on 27 guests on 26 hosts at [Tart](https://github.com/openai/tart/issues/1261), [Apple's forum](https://developer.apple.com/forums/thread/830118) and [Motionbug](https://motionbug.com/virtualising-macos-27/).

## 27.3.1 starts: what it took

28 December 2026, Pedro's Mac, one night after the plan. Way B works: the disk that we built starts Apple's kernel, Apple's launchd, all volumes and boot tasks, and answers commands (`sw_vers`: 27.3.1, 26C91), with 179 processes at that moment. With a test user it logs in by itself and shows the desktop: Dock, Finder, Terminal, wallpaper, blurred backgrounds, drawn by the virtual graphics card. The pictures were looked at **[M]**.

First command, from our script's start, with a talkative console, so no proper measurement yet: 5.1 to 5.4 s on a fresh disk (8 starts), 2.8 s on the second start of a disk that keeps its changes, 1.6 to 2.3 s after that (about 25 starts). The desktop itself: one start so far.

The disk is made in one of our recovery VMs with Apple's own tools: `newfs_apfs`, `mtree` with the image's list, `apfs_sealvolume`. Neither `asr` nor an installer is needed. Apple's system image decrypts to a plain APFS disk of 14.4 GB, its volume without a seal. Sealing took 46.5 s, and the hash equals the one that Apple signs. With one byte added to one file the same step refuses.

### Each change, why, and whether a clean way exists

| | Change | Why | Clean way |
|---|---|---|---|
| 1 | **What the kernel is told about its disk.** Device tree, `chosen`: the volume group, Preboot's UUID, the path of the boot objects, the snapshot's name, the system volume as the root. The marks of a restore system go: `osenvironment`, `boot-type`, `boot-command`, the argument `-restore` | On a Mac, Apple's boot program iBoot writes these. We start the kernel without it, with the restore image's device tree. Without the root's UUID the kernel took Preboot for the root and found no launchd | This is the clean way: the same fields that iBoot fills in |
| 2 | **The volume group's id is written into the system volume by a tool of ours**, before the seal | `diskutil` adds a Data volume only to a system volume that has a group already, and `newfs_apfs` can't give one. The seal doesn't cover it: the hash is still Apple's | An installer sets it through a call of APFS that we haven't looked for. No program of Apple's is changed by ours |
| 3 | **Nothing in the kernel for the seal, since 28 December.** Before, a jump kept it from asking for Apple's signature on the seal. Now it gets the volume's hash from Apple's download in the device tree, as from a Mac's firmware, and checks the volume itself | A Mac's firmware does this on every start. How: "The system volume's own check" below | This is the clean way for the kernel. Our loader could also check Apple's signature on the hash, which the firmware does and we don't yet |
| 4 | **The two cryptexes (libraries, Safari) lie on Preboot as plain files**, and their lists of trusted programs are given to the kernel at the start | An early program of Apple's would attach their images, and asks for the same kind of signature. It ends with an error, and the system finds the files where the images would have been | Yes, with the same ticket |
| 5 | **A second disk of 5 GB, nearly empty, with the small volumes of Apple's helper partition** (iSCPreboot, xarts, Hardware, Recovery) | launchd's boot tasks mount them and give up without them. A container of the real size, 540 MB, takes too few volumes with this tool, so it became a disk of its own | Partly: the partition can move to the first disk. One volume's role (xART) can't be given with `newfs_apfs`, so our tool writes it, as in 2 |
| 6 | **As with recovery today:** the check of the root disk and of each signed page is skipped, System Integrity Protection is off | Speed, and programs of ours. Not needed for the start itself **[G]** | Yes: `UVM_VMM_SECURE=1` takes them back. Not tried yet with the full system |
| 7 | **On the Data volume:** our service with its launchd entry, and the empty file that says "set-up done". Our program's checksum is in a trust list of ours | Something has to answer commands, and Setup Assistant would wait for a person. Without the list the kernel ends our program, since it asks for rights that only Apple's programs may have | Yes: a service without those rights, signed by a developer. Then no list is needed |

For the login and the desktop, on top:

| | Change | Why | Clean way |
|---|---|---|---|
| 8 | **The VM has a network card** (`NET=1`) | macOS 27's clock service names its clock after a network card and waits for one, and the window server waits for the clock service. Without a card the screen stays black for ever, and nothing says why | This is it: every Mac has one. It need not lead anywhere |
| 9 | **A user, made by Apple's `sysadminctl`, and automatic login** with the older file `kcpassword` | Nobody is there to type. `sysadminctl -autologin` ends with error 22, probably for want of a secure element | For a VM that a person uses: none of it, they log in |
| 10 | **That user's setting `MiniBuddyLaunch` is off** (in `com.apple.loginwindow`) | Setup Assistant otherwise comes back at each login, with questions for a person. None of them was answered | A person goes through it once. Administrators have Apple's `SkipSetupItems`, not tried |
| 11 | **The VM keeps its identity** (`system-id`) from start to start | With a new one each time macOS takes itself for another Mac at every start and leaves a set of settings behind each time. That was our test script's fault, uvm keeps it already | This is it |

So four of Apple's rules are bent: 3, 4, 6 and 7. A ticket from Apple would settle 3 and 4. Not one file on the system volume differs from Apple's.

### What crashes

`mobileactivationd` ends itself after asking the secure element, which this VM doesn't have, for the owner's certificate. `iomfb_bics_daemon`, which adjusts a built-in display, finds no such display's data and reads from address 0. Neither kept anything from working that we've tried. `iomfb_fdr_loader`, `Kerberos.digest-service` and `peakpowermanagerd` end with an error. The other services run or wait to be asked.

**Two faults are open.**

- **`iconservicesagent`, which draws icons, crashed** in the VM, up to 18 times in ten minutes. Then launchd starts it only every 320 s, and every app that needs a new icon waits, Terminal too. Found and cured on 29 December: see [decisions.md](decisions.md#graphics-memory-only-what-the-card-changed-goes-back).
- **A window came out scrambled** in 2 of about 45 starts, both times Setup Assistant's at a user's first login, once with a part of the menu bar. Counted afterwards: 0 of 12 first logins, 6 at each level of the card. Cause unknown. Recovery hasn't shown it in any picture.

## How long 27.3.1 takes to start

Measured on an M5 Max on 28 December 2026, from a disk where the test user had logged in once, with other programs open on the Mac (load 2 to 6). Median of the starts, counted from the VM's start.

| To | Time | Starts |
|---|---|---|
| our agent's first command, kernel messages on the serial line | 2.15 s | 10 |
| the same with a quiet line | 2.0 s | 10 |
| the Dock runs | 5.4 s | 8 |
| the desktop's picture | about 7.4 s | 8 |
| the desktop's picture with the graphics card's compiled programs kept from the start before | 6.6 s | 8 |

**A wait that isn't needed, taken out on 28 December (`CLOCK_WAIT=on` brings it back).** Apple's clock driver, `IOTimeSyncFamily`, looks for a device called `timesync` for 2 s after the kernel's start. The virtual machine's tree has none. The window server connects to `clocksyncd` at its start, that waits for the driver, and the login window waits for the window server. Two changes together:

1. The tree has `/arm-io/timesync` with `local-clock` 0. The driver then does at once what it did after 2 s: it counts by the processor's clock.
2. The driver then takes a number from the first network card, and waits one more second for further cards. That second is one instruction in the driver, the only place in it where a second is given to a call (checked in 11.3, 11.7.11, 12.6.1, 13.6, 14.6.1, 15.6.1, 26.6.2 and 27.3.1). It's changed in the VM's memory to 0.05 ms.

The driver's service is there 0.96 s after the kernel's start instead of 1.93 s (27.3.1, one start each, from the system's own log). Measured in 27.3.1 on an M5 Max with eight processors, eight starts each in turns and in both orders, load 6 to 8 from other work:

| | with Apple's wait | without |
|---|---|---|
| the Dock runs | 4.95 s (4.17 to 5.24) | **3.78 s** (3.20 to 4.60) |
| the desktop's first picture | 6.80 s (6.44 to 7.06) | **5.81 s** (5.10 to 6.31) |
| the whole picture | 7.47 s (7.05 to 8.31) | **6.35 s** (5.80 to 6.81) |

**The first command: 1.0 s instead of 2.0.** Since macOS 13 launchd starts what lies in `/Library/LaunchDaemons` only after the list of background items is there (Login Items in System Settings). What lies in `/Library/Apple/System/Library/LaunchDaemons`, Apple's own folder on the Data volume for add-ons, doesn't wait. Our agent's plist lies there now, with the `restricted` mark that Apple's own files there have. The system volume stays unchanged.

| | in `/Library/LaunchDaemons` | in Apple's folder | the same, eight processors |
|---|---|---|---|
| 27.3.1, first command | 2.0 s (10 starts) | – | **1.01 s** (0.93 to 1.05, 16 starts) |
| 26.6.2, first command | 2.2 s (2 starts) | 0.94 s (3 starts) | **0.93 s** (0.92 to 0.94, 4 starts) |
| 26.6.2, the login window's program runs | 2.3 s | 1.99 s | **1.14 s** |
| 15.6.1, first command | 2.19 s (1.82 to 2.25, 3 starts) | 0.88 s (0.88 to 0.89, 3 starts) | **0.87 s** (4 starts) |
| 15.6.1, the login window's program runs | 2.26 s | 1.27 s | **1.11 s** (1.09 to 1.19) |
| 14.6.1, first command | 2.18 s (2.09 to 2.28, 3 starts) | 0.81 s (0.80 to 0.87, 3 starts) | **0.79 s** (0.78 to 0.80, 4 starts) |
| 14.6.1, the login window's program runs | 2.25 s | 1.13 s | **0.95 s** (0.91 to 0.98) |
| 13.6, first command | 2.42 s (2.27 to 2.84, 3 starts) | 0.63 s (0.62 to 0.64, 3 starts) | **0.63 s** (3 starts) |
| 13.6, the Dock runs | 2.78 s (2.77 to 3.12) | 2.88 s (2.84 to 3.05) | **2.43 s** (2.35 to 2.59) |

The three versions in the middle were measured on 29 December on disks made again from Apple's download, before anybody had logged in, load 2.7 to 3.6. Their login windows were looked at. 12.6.1 and 11.7.11 have no such list: 0.64 and 1.1 s with the agent where it was.

**An open fault: the logo that stays.** In about a quarter of the starts the Apple logo stays for more than 14 s, up to 22. The login window then waits for the window server, and that for a job on the graphics card (`desktop_window_effects_update`, 150 to 430 ms each). It isn't the kept programs (2 of 8 with them, 2 of 8 without), nor a VM that has been idle, and the Mac's own graphics card was quick at the same time.

## One app without the desktop

Wanted: Terminal, Calculator, Safari or any other app alone on the screen of a full macOS, sooner than the desktop. It works in 27.3.1 since 28 December 2026. The files are in [`arm64-boot-test/full/one-app`](../../arm64-boot-test/full/one-app/README.md).

From the VM's start, eight processors, the card's compiled programs kept, load 5.5 to 5.9 from other work. Median of the starts (lowest to highest).

| App | Window | Picture on the screen | Starts |
|---|---|---|---|
| Terminal, with zsh's prompt | **3.09 s** (3.03 to 3.12) | 3.18 s | 5 |
| Calculator | **3.35 s** (3.34 to 3.45) | 3.75 s | 5 |
| Safari's start page | **3.85 s** (3.83 to 3.89) | 3.82 s (3.79 to 4.27) | 5 |
| TextEdit | 3.16 s | 3.75 s | 1 |
| System Settings | 3.65 s | 4.01 s | 1 |
| Chess, with its board in 3D | 4.02 s | 4.46 s | 1 |
| *Calculator beside the whole desktop, card programs not kept* | *7.1 to 9.1 s* | – | 3 |

Pictures are taken every quarter to half second, so the second column can be that much late. The prepared disk holds nothing about any app, and the last three weren't tried while this was made. A command typed into Terminal ran, and Calculator showed 42 after 7 × 6, both without a click before.

### What a login gives an app

- **A session of its own.** Without one the window server says "we don't have a LS session yet", puts no program in front and shows no window. The login window makes it.
- **The Finder.** The login window counts Dock, Control Centre, SystemUIServer and Finder. Without the Finder it writes "Failed to launch quorum of system applications, logging out immediately". The Dock may be missing, and so may the other two together.
- **27 agents**: settings (`cfprefsd`), app register (`lsd`), sandbox (`secinitd`, `containermanagerd`), certificates and keychain, clipboard, menu bar, fonts, icons, plug-ins, text input.

### Each change, and why

| Change | Why | What it gave |
|---|---|---|
| 465 of 491 agents of the user's session switched off in launchd's list | About 450 services start within a second after the login, and each step of an app's start is 5 to 20 times slower beside them | Calculator's window 3.6 s instead of 6.0 s (3 starts each) |
| 69 system services switched off in the same way (71 until 29 December, see below the table): Wi-Fi, cameras, Find My, analytics, updates, backup, Siri's models | They start beside the login window, before the user's session | 0.2 to 0.3 s |
| Our helper asks for the app as soon as the session exists | launchd holds back everything that isn't asked for ("on-demand-only mode"), 5.4 s in the start we read | without it the app starts after the Dock |
| `Installer Progress` is ended at that moment | It draws the login's progress bar, and the login window waits until the bar has run to its end, 0.9 s | the picture about 0.5 s earlier |
| `AccessibilityUIServer` and six more of the 8 jobs in `/System/Library/LaunchAngels` are off since 29 December. The one that shows permission questions stays | That helper starts about 2 s after the app and becomes the active program without a window of its own. The menu bar stays the app's, but its window is drawn as not in use: grey buttons, no text cursor. A real accessibility window (Zoom, captions) wouldn't come up in this form | right buttons and cursor, looked at in Terminal, TextEdit, Calculator, Safari, Dictionary and System Settings |
| The app is opened with Apple's `open`, and once more until it's in front | A program started bare gets no "open" event: Terminal then makes no window. While the login lasts no other app may come to the front | the keyboard works at once |
| The list of apps to reopen is removed when the disk is prepared | A Terminal from the last login started too | – |

**Two services stay on after all:** `bluetoothd` and `biometrickitd`. Without the first, the sound service (`coreaudiod`) asks for it again at once whenever it gets no answer, without a pause and without an end: 422,000 lines in the system's log within 2 s, and one processor busy as long as the app is open. Without the second, the login asks 1,600 times in 0.2 s before it goes on. Neither makes the start slower or faster (3 and 4 starts each, in turns). Found by counting the log's lines by program.

### Two waits in the login, since 29 December

[`quick-login.sh`](../../arm64-boot-test/full/quick-login.sh) takes both out, and `--undo` puts them back. No file of the system volume changes.

| Change | Why | Terminal's window is made after |
|---|---|---|
| none | | 2.59 s (2.54 to 2.73) |
| The test user's password hash has 1 round instead of 158,730 | A check of the password takes 0.1 s by design, up to 0.4 s in the crowd of a start, and the login checks up to five times: first an empty password, to see whether the user has one at all. The password of a throwaway VM protects nothing | 2.29 s (2.26 to 2.42) |
| The same, and `MCXMechanism:login` is out of the login's steps (`security authorizationdb`) | It fetches a company's settings for a managed Mac, 0.13 s, and there are none | **2.16 s** (2.13 to 2.21) |

Five to ten starts each in turns, 27.3.1, eight processors, load 2 to 5, 29 December 2026. This clock is another one than in the table above: it stops when the window exists. The card's pictures come twice a second, so they can't show how much sooner the window is seen. A wrong password is refused as before.

**The whole desktop gains nothing clear** from the rounds: the Dock runs after 4.25 s against 4.45, with 3.8 to 5.3 s from start to start (4 to 5 starts each). There the 450 services are the limit, not one wait.

### Tried, and no help

- **No login at all**, with a helper of ours in the login window's place. The window server accepts it with Apple's entitlement for that, but the app's windows stay off the screen. `SLSessionOwner` gives a program in an audit session of its own nothing back, and it can't connect any more ("not permitted to connect … before login").
- **No login, by making the full system look like the Recovery** (29 December, 50 minutes, parked). The Recovery shows its apps without a login, so the full 27.3.1 got what sets it apart, one thing after the other. The login window ended (`launchctl bootout`), the variable `__OSINSTALL_ENVIRONMENT`, which the Recovery's launchd gives every program, set for all services, and the window server, `launchservicesd` and `coreservicesd` started again with it. Ten of the user's agents (clipboard, menu bar, fonts, icons, text input) loaded as system services instead, which launchd accepts once their session type is taken out. The kernel's answer to "is this recovery?" changed to yes. The apps then start, get their menus and make their windows, and an opened menu of Terminal was even on the screen. The windows themselves stay hidden: "we don't have a LS session yet", as before. Two things learned: with `talagentd` among the services every app waits for its answer without end, and with the kernel saying "recovery" Calculator ends at once. Not found: who gives the window server its session in the Recovery. Its own log there would say so; `launchctl` refused to turn it on in the plain test VM ("Reentrancy avoided").
- **`com.apple.InstallerProgress` switched off for good**: the login waits 2 s longer and the screen stays black.
- **All four of Dock, Control Centre, SystemUIServer and Finder switched off**: the user is logged out.
- **Taking over more or less of the VM's memory ahead** (0, 2 or 5 GB): 6.08, 6.15 and 5.91 s, no difference (3 starts each).
- **Letting the disk's reads go side by side** where a VM keeps its writes apart: 6.23 s against 5.73 s, no gain, so it's not in.
- **The window server started by a job of ours, before the login window asks for it**: 0.1 s alone, nothing on top of the quick login (5 starts each).
- Busy processors or an empty file cache alone don't explain the crowd's price: a settled VM opens Calculator in 0.28 to 0.31 s, 0.59 to 0.65 s after `purge`, and 0.32 s beside eight busy loops.

### Open

- What an app does later may ask for something that is off: location, calls, sharing, media keys, Siri. The app tests have to run in this form too.
- Only 27.3.1 is tried. The lists fit its names.
- What's left before the user's session: the window server's own start 0.28 s, the login window's preparation 0.33 s, the keychain with its helpers 0.29 s.
- The window and its picture come together (29 December, card's pictures counted every 0.02 s). The 0.9 s that stood here came from pictures counted twice a second and from another clock.
- The first start of an app has the window server translate 59 to 81 small drawing programs, 0.34 s of work beside the start. They stay on the user's disk after that. With them there the picture isn't sooner.

## Without a window: four services that can stay out

1 January 2027. **Written and checked on Linux, not started on a Mac yet.** The idea comes from the list of files of Apple's server system 27.2.1, a cut-down iOS, which runs programs without these four. That macOS does too is our guess, and the trial below is there to find out.

Recovery's start without a window gains nothing from it: it never starts Apple's `launchd`, so none of the four runs there.

`uvm-boot-test full run VERSION COMMAND` starts a full system without a window and without a login, runs one line of shell as root and ends with its status. All of Apple's services run, unless `UVM_LEAVE_OUT` names some of the four, with commas, or says `all`:

| `UVM_LEAVE_OUT=` | What it does in macOS | What may be lost without it | Apple's job |
|---|---|---|---|
| `runningboardd` | keeps account of apps and what they hold: priorities, time in the background, sleep | apps with windows or from Apple's frameworks may not start. Plain programs don't ask it | `com.apple.runningboardd` |
| `tccd` | asks for and keeps permissions: Documents, Desktop, camera, control of other apps | **a protection.** Nothing can be allowed any more. Most likely macOS refuses what needs a permission, which also hits a build in `Documents` | `com.apple.tccd.system`, and the user's `com.apple.tccd` |
| `sandboxd` | helps the kernel with sandboxes: writes down what was refused and answers some requests for more | **part of a protection.** The kernel still holds programs in their sandboxes, but reports are missing | `com.apple.sandboxd` |
| `powerd` | sleep, battery, and what keeps the Mac awake | `caffeinate` and the like get no answer. Shutting down could take longer | `com.apple.powerd` |

Each set has a small disk of its own, made out of the desktop's at its first start, so the normal one never changes. In it `launchctl disable` switches the jobs off. The system volume keeps Apple's seal.

### The trial

`uvm-boot-test full trial VERSION [ROUNDS]` compares six kinds of starts in turns: all services, without each one, and without all four, five starts each. In each it takes the time to the first command, and 30 s later the number of processes, the memory in use, and whether each of the four runs. Then it tries a command, a file of the user's, a file in `Documents`, a sandbox, a disk image, the network's address, a web request, and a build, and measures the shutdown. Crash reports are listed by name. The table goes to `trial.md` in the version's folder, each value to `trial.tsv`.

| Setting | What it's for |
|---|---|
| `UVM_TRIAL_COMPILER=FILE` | zig 0.15.2 for Macs with Apple silicon, as PyPI serves it (`ziglang-0.15.2-py3-none-macosx_12_0_arm64.whl`, 93 MB). It goes onto the six disks. macOS has no compiler, so without it the build isn't tried |
| `UVM_TRIAL_SITE=HOST` | the web request's server, `swscan.apple.com` if unset. In a session of the boot test app only a few of Apple's servers can be reached, so there it may fail in all kinds alike |
| `UVM_TRIAL_QUIET=SECONDS` | the wait before counting, 30 if unset |

**What decides:** a service can go by default only if all that works with it works without it, and the gain is larger than the spread between equal starts. `tccd` and `sandboxd` are protections, so they stay a choice in any case.

## 26.6.2: what differs from 27

- **The seal.** The restore disk of 26.6.2 is a small one without the tools. 27.3.1's restore disk does the work, and the volume gets exactly the hash that Apple signs for 26.6.2.
- **The ticket.** 26.6.2's kernel starts and mounts the volume, then launchd finds no system libraries. In 27 they're found as plain files in the Preboot volume. In 26 the part of launchd that prepares the system, `libignition`, first wants the ticket that Apple's installer gets for a machine, `cryptex1/current/apticket.vma2macosap.NUMBER.im4m`, and looks nowhere else without it. The boot argument `ignition_level` below 3 skips the ticket, but then only the system volume itself is searched.
- **A link in the system volume** to the libraries isn't a way: it breaks the seal, and the kernel stops ("volume seal is broken").
- **What a ticket names** ([ticket-facts.py](../../arm64-boot-test/rig/ticket-facts.py) prints it from Apple's manifests): the board `vma2macosap` (0x20), the chip 0xFE00, one number of the machine, and the hash of each part. There is a second kind for the images with the libraries (`Cryptex1`, chip 0xFF10), which names a kind of machine and no number. 27.3.1 adds `Ap,VM`.
- **What the ticket's request needs.** Apple's signing service answers "STATUS=8, An internal error occurred" to anything malformed. Signed are: `@HostPlatformInfo`, `@VersionInfo`, `@UUID`; for the first kind `@ApImg4Ticket`, `@BBTicket` and the board's numbers with a made-up machine number, for the second kind `@Cryptex1,Ticket`, the `Cryptex1,...` numbers of the image's manifest and a nonce; and of each part only what its restore rules leave (`Digest`, `Trusted`, `EPRO`, `ESEC`). Parts without rules stay out. The request needs no account and nothing of a real machine: one of each kind for 26.6.2 and 14.6.1, one of the first kind for 27.3.1.
- **Where things lie.** Under `Preboot/VOLUME-GROUP/cryptex1/current/`: the second kind of ticket as `apticket.vma2macosap.NUMBER.im4m`, where NUMBER is the machine's; Apple's image with the libraries as `os.dmg` with `os.dmg.root_hash` and `os.dmg.trustcache` as Apple ships them, and the same three as `app.dmg` for Safari; and `os.clone.dmg`, which `libignition` wants besides, a clone that takes no room. Under `Preboot/Cryptexes/`: the empty folders `OS`, `App` and `Incoming/OS`. With the first kind of ticket in that place the kernel refuses the list of trusted programs (error 89).
- **What the kernel then says**: "successfully validated the payload and the manifest" and "successfully validated on-disk root hash" for both images. Nothing of ours takes part in that check.
- **Result**, 2026-12-28, M5 Max: 26.6.2 (25G83) comes up to the desktop, the system volume mounted sealed. Median of six starts with a user who had logged in before, load 4.7 to 7.0: first command 2.2 s, Dock 4.2 s, Finder 5.1 s, the desktop's picture 7.7 s (6.3 to 8.8). The first start of a new disk takes 5.2 s to the first command.
- **The system volume's own check** needs no change in the kernel either. A Mac's firmware checks Apple's signature on the volume's hash and hands the hash over in the device tree: `system-volume-auth-blob` under `/chosen/secure-boot-hashes`. It wants the whole 208 bytes of Apple's `SystemVolume` part (what is inside the `im4p`), not one of the hashes in it and not the signed form. Then the kernel reads the volume's seal itself and says "successfully validated on-disk root hash". With anything else it stops ("could not validate root hash"). 26.6.2 and 27.3.1 both pass, and no ticket is needed for it. Our loader doesn't check the signature on the hash as a Mac's firmware does. The hash comes from Apple's download.
- **The welcome assistant.** With 27's settings for a user who has seen it all, 26.6.2 still showed it. `loginwindow` starts it when `MiniBuddyLaunch` is set, and the assistant writes that per machine (`ByHost/com.apple.loginwindow...plist`), which goes before the user's own setting of the same name. `defaults -currentHost write com.apple.loginwindow MiniBuddyLaunch -bool false` ends it for good. Neither `~/.skipbuddy` nor the user's own setting does. After that the desktop comes with the Dock, the Finder and the widgets.

## 15.6.1 to 12.6.1, and what the older versions need

The steps of 26.6.2 worked for 14.6.1 at the first try: the restore disk's tools of 27.3.1, the same places on Preboot, the hash in the device tree, the second kind of ticket (Apple still signs it). The first kind of ticket isn't needed by any version so far.

- **The image has a partition table.** 26 and 27 pack the system volume as a bare APFS container. 14's image is a disk with an EFI partition before it, and the APFS partition starts at a place that isn't a multiple of 4,096 bytes. The partition is moved to the start of the file, 5 s for 10.7 GB. Apple's hash of the volume still fits.
- **Room.** Download 8.4 GB, unpacked 10.9 GB, the libraries' image 5.2 GB. The finished disk holds 16.5 GB. At most 21 GB at once when each file goes as soon as the next step is done.
- **Time.** 11 minutes from the download to the first start, 80 s of it for the seal.
- **The background is a film** in 14 and 15, and it shows. We first took it for missing, because our picture came from the moment of the shutdown, when the background is already gone. QuickTime Player plays the same film (4K, HEVC) in 15.6.1.

- **13.6: the hash of the second ticket.** 13 compares the ticket for its libraries with the machine's boot policy. The hash (SHA-384 of the ticket, 48 bytes) goes to `/chosen/asmb` as `lp-spih`. Without it: "manifest constraint violated: spih".
- **13.6 and 12.6.1: a settings store.** `AppleImage4` writes a nonce when it starts and first waits for the resource `IONVRAM`, which only the driver of a settings store publishes. Our machine passes the settings as a block (`nvram-proxy-data`) and has no such driver. apfs then gives up on `AppleImage4` after 10 s. The boot policy's driver waits for the same resource, so setting a user's password hangs. For now two changed words in the kernel's memory make `AppleImage4` publish the resource itself (three in 12.6.1). In 12.6.1 its description also names the resource as a condition for starting (`IOResourceMatch`), so that says `IOKit` instead. A real store, as Apple's VMs have it on a second virtio disk, would make all of this unnecessary. Not built yet.
- **14.0 needs both of 13.6's changes, 14.6.1 neither.** The two words are found in each kernel now, by the names in it (`full/words.c`): in `AppleImage4`'s start, the second of two calls becomes the one that says "there is a settings store". The finder gives 13.6 the words that were found by hand, and nothing for 14.6.1, 26.6.2 and 27.3.1. With the words but without the ticket's hash, 14.0 stops after 0.2 s with "waitForService (AppleImage4) failed". That line misleads: another start without the second word said "manifest constraint violated: spih". With both: first command after 0.72 s, desktop after 2.6 s, load 13. All of 13.x and 14.x other than 14.6.1 get both; only 13.6 and 14.0 are tried.
- **In 26 GB of room.** A finished disk takes 17 GB, but making one took 45 at its peak: the download, the unpacked image and the disk side by side. Each piece of the download is given back to the Mac's disk (`F_PUNCHHOLE`) once it's unpacked. Apple's archive tool gets the download through a pipe, so that we know how far it is. Tried with 14.0, whose image isn't encrypted; for 15 and later only with 300 MB. With enough room the download stays until the disk is done, because a stopped try can then go on.
- **12.6.1: the hidden disk.** Its kernel hides every disk but the root's from programs until all drivers are quiet, and launchd's first step needs the helper volumes (`xART`, `iSCPreboot`, `Hardware`) before that. They lie on a disk of their own here. One changed word in `IOService::doServiceMatch` leaves them visible. With the helper volumes as a partition of the system's disk, as on a Mac, no change would be needed. Not built yet.
- **12.6.1 has no images with libraries and no second ticket.** The libraries are on the system volume.

| Version | First command | Dock | Finder | Desktop's picture | Load |
|---|---|---|---|---|---|
| 26.6.2 (25G83), 6 starts | 2.2 s | 4.2 s | 5.1 s | 7.7 s (6.3 to 8.8) | 4.7 to 7.0 |
| 15.6.1 (24G90) | 2.4 s | 3.7 s | 3.8 s | 5.8 s (5.1 to 6.3) | 4.7 to 8.5 |
| 14.6.1 (23G93) | 2.3 s | 3.2 s | 3.6 s | 6.0 s (5.6 to 6.3) | 5.2 to 6.4 |
| 13.6 (22G120) | 2.7 s | 3.1 s | 3.2 s | 5.3 s (5.1 to 8.1) | 3.0 to 3.6 |
| 12.6.1 (21G217) | 0.64 s | 2.6 s | 2.7 s | 4.3 s (4.3 to 4.8) | 5.2 to 6.7 |

Medians of five starts each on an M5 Max, 28 December 2026, from the VM's start, with a user who had logged in before. The desktop's picture is the first full one, and the background can still follow after it.

12.6.1's first command comes 1.6 to 2 s earlier than that of every later version. It's the only one here without library images to check and mount before process 1 goes on; whether that is where the time goes isn't measured yet.

### 11.7.11 (20G1443), 29 December 2026

The last version of macOS 11 starts to its desktop with Apple's kernel as it comes, without a ticket. It needed the most, because it expects a chip where later versions expect a virtual machine:

- **The system volume** is found by `boot-uuid`. By a matching rule, as in the later versions, the kernel mounted the volume itself in place of its sealed snapshot.
- **The disk has to be a built-in one.** The kernel takes a system only from a disk whose driver says so (`EmbeddedDeviceTypeRoot`). The driver of the virtual disk doesn't, so it gets a second entry in its own list of matches that does.
- **The clock.** 11 asks a chip on the board for the date. Our VM program answers that one question. Without it the login and every certificate live in 1970.
- **The chip's own cipher and settings store.** `AppleImage4` and the driver behind user passwords wait for both, 42 s and then without end. They go on without them now. This VM's secrets are bound to nothing but the VM's own disk.
- **The helper volumes** have to be made by 11.7.11's own recovery. It can't read the ones that 27.3.1 made.
- **The user** is made with `dscl`, since `sysadminctl` hangs.

Five starts in a row on 29 December, load 7 to 8.5, from the VM's start (lowest to highest): first command 1.1 s (1.0 to 1.5), window server 1.2, Dock 2.8 (2.7 to 3.6), Finder 2.9 (2.8 to 3.6), the whole desktop 3.0 s (2.9 to 3.7). The first of the five is the slowest in every column. That makes it the fastest full macOS here. Its disk is deleted again to make room; the scripts and the list of what it needs are kept.

What isn't right yet stands in [broken.md](broken.md).

## For later: a full disk made on Linux

[Project Malum](https://github.com/Cam396/ProjectMalum) builds a disk with all of macOS 27.2.1 from Apple's download on Linux, without a Mac: `core/installer/apfs_write.py` writes the APFS volumes, `boards/raspberry-pi-5/installer/linux_build.py` the whole disk. The system's image stays as it is and is only registered in the new container, so nothing is stored twice. MIT. For us it would move the making of disks from Macs to Linux runners. Read on 29 December 2026, nothing tried. Their systems start with the check of the system volume's seal off, so it doesn't say how to keep ours.
