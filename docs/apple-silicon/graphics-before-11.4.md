# Drawing with the graphics chip on macOS before 11.4 (Apple silicon): every way

**Decided by Pedro on 30 December 2026: "On by default, keep it documented and let the user disable this patch at their command".** The first section says what the app does now. The rest is the page of 28 December that the decision rests on; where it says "off by default" or "waits", the first section holds.

## What the app does since 0.0.67

macOS 11's Recovery can't draw with the Mac's graphics card in any release. The app gives it what's missing:

| Release | Where the drivers come from | What's borrowed |
|---|---|---|
| 11.0.1 to 11.3.1 | **another release, macOS 11.4** | four kernel drivers and the Metal file, from 11.4 |
| 11.4 to 11.7.11 | the full system of the same release | the Metal file. The kernel drivers are in Recovery already |
| all | the full system of the same release | two libraries, which Recovery's library cache lacks |

11.0.1 to 11.3.1 aren't that macOS alone with this on. The app says so at each start, in the text under the lists, in the note of what was downloaded (`complete.txt`), and in the automatic tests, where such a version is called `11.3+graphics-11.4`.

### Each file, and what we change in it

| File | From | Changed |
|---|---|---|
| `IOGPUFamily.kext` | 11.4 | no |
| `IOMobileGraphicsFamily.kext` | 11.4 | no |
| `AppleParavirtIOSurface.kext` | 11.4 | no |
| `AppleParavirtGPUIOGPUFamily.kext` | 11.4 | no. IOSurface of 11.0.1 to 11.2.3 lacks one function that it names for the hardware cursor: four instructions of ours answer |
| `AppleParavirtGPUMetalIOGPUFamily.bundle` | 11.4, or the full system of the same release | 4 bytes, so that Metal learns that a shader may read the picture it draws on. Without them window corners are black. The page's checksum in the file's own list is renewed, and that list's checksum goes into the VM's list of trusted programs (`old/card.c`, `old/corners.c`) |
| `libAppleParavirtCompilerPluginIOGPUFamily.dylib` | the library cache of the release's own full system | turned back into an ordinary file and signed anew (`old/lift.c`). Up to 11.3.1 it's called `libAppleParavirtCompilerPlugin.dylib` there and gets the name under which 11.4's Metal file looks for it |
| `MetalSerializer` | the library cache of the release's own full system | the same way |

In the joined kernel of 11.0.1 to 11.2.3, 25 instructions of ours lengthen the record for a new picture from 612 to 628 bytes (`older_swaps` in `old/place.c`). `CAEnableFramebufferCompression` and `CAEnableIOSurfaceCompression`, two settings of Apple's, are off in all of macOS 11. The four kernel drivers replace the release's own in the joined kernel. In a VM only they use the two shared ones.

Nothing on Apple's side is changed: the files are fetched from Apple's own images, and only in the pieces that are needed: 57 to 66 MB of an image, 77 MB of a whole update, and 5 MB of 11.4's image where that lends. Each finished file has to have the SHA-256 in `old/fetch/card-files.txt`, or the start ends with an error. `rig/card.py` makes that list on Linux from the same images, with the same code.

### How to turn it off

- **In the app:** pick a version of macOS 11 and take the tick off "On the graphics card". It counts for all of macOS 11 and stays.
- **In a command:** `OLD_GRAPHICS=off uvm-boot-test open terminal 11.3`. `OLD_GRAPHICS=on` turns it on where it is off.
- `UVM_VMM_SECURE=1`, which takes back our other changes, turns it off too, unless `OLD_GRAPHICS=on` is set.

Off means the plain screen, drawn by the VM's processors, and no file of another system. The files for starts with these drivers lie in a folder of their own (`other-macos/VERSION/graphics`), so nothing of them is in the kernel or on the disk of the other start. Both share a copy of the downloaded Recovery, which APFS keeps once.

### Where it's on

**Since 0.0.70 it's on for all of macOS 11.** The rule was that a release gets it only after all of its Recovery's apps have passed the automatic tests on a real Mac, with a proof that macOS drew on the graphics card. That holds for all 33 since "The fifth round" below. What it costs: up to 80 MB more to download and about 2 GB more on the disk for each version.

Before that: 0.0.67 had it on for 11.0.1, 11.2.3, 11.3 and 11.7.11, where the window server and Terminal had drawn on 28 and 30 December; its first test round took that back. Since 0.0.68 the tick in the app or `OLD_GRAPHICS=on` turns it on for all of macOS 11.

11.0 (20A2411) came only on the first Macs with an M1, and Apple offers no download of it.

The app's Automatic Tests do every release from 11.0.1 to 11.3.1 with and without the drivers, and eight starts of each in turns ("11.0.1 to 11.3.1" in that window). The first round, Pedro's M5 Max, 30 December 2026, Boot Test 0.0.67:

| | Drivers on | Off |
|---|---|---|
| 11.0.1 | Terminal and Startup Disk pass, sharp and in the right size. **Disk Utility and Safari end the VM**, twice each. DiagsLoader's picture is all white | all pass (DiagsLoader's few words on black were counted as nothing drawn, the test's fault) |
| 11.3.1 | **not on the card**: the results are those of the plain screen, with pictures equal to the last pixel | all pass. Terminal's picture 1.08 s after the VM's start (1.06 to 1.09, 7 starts), scrolling 0.19 s |
| 11.1, 11.2, 11.2.1, 11.2.2, 11.2.3 | **Disk Utility and Safari end the VM or let it hang**, as in 11.0.1; Terminal and Startup Disk pass; DiagsLoader draws nothing at first, then runs (11.1: not at all) | all pass (DiagsLoader of 11.1 as in 11.0.1) |
| 11.3 | not on the card, as 11.3.1 | all pass |

The second round, the same Mac and day, Boot Test 0.0.68, with a proof that the card drew. Only 11.0.1 and 11.7.11 had their turn (the disk, see journey note 96):

| | Drivers on | Off |
|---|---|---|
| 11.0.1 | **no app ends the VM any more**, Disk Utility passes with its small job. Terminal and Safari draw nothing in the first try and pass in the second, DiagsLoader draws nothing twice. Terminal's picture after its start 0.92 s, 8 of 8 starts | all pass, 0.91 s, 8 of 8 |
| 11.7.11 with its own drivers | the same | all pass, 0.78 s (0.74 to 0.81), 8 of 8; with drivers 0.91 s |

**The empty windows [read in the results, not explained].** The first try is in a VM where other apps were open before, the second in a fresh one, and in the sixteen starts Terminal was the first app and always drew. So something runs out. Our test takes a picture of the window twenty times a second, and DiagsLoader's window, as large as the screen, had a picture at first and none 2.5 s later, as the first app of its VM. **[guess]** The pictures that the window server makes for the test use something up, and it isn't known whether what the person sees goes empty too. Since 0.0.69 the test takes fewer pictures, counts them, and keeps a picture of the VM's screen as the card shows it.

**The third round, Boot Test 0.0.69, 30 and 31 December, the same Mac:** all from 11.1 to 11.7.10, with the card proven in use. Terminal, Disk Utility and Startup Disk pass at the first try in every one, and 8 of 8 starts. Safari does from 11.2 on. Scrolling takes 0.05 to 0.07 s of the window server's processor time against 0.20 to 0.31 s without the card; Terminal's picture comes at the same time, within a few hundredths of a second.

- **DiagsLoader** passes as the first app of a VM (not in 11.1), and its window's picture is empty as a later app, in every version. The VM's real screen, 2.5 s after the app's start, shows it complete in 13 of 31 versions. In the others the screen is black, has only the menu bar, or still the app before. 300 pictures in a row of Terminal's window: none empty. DiagsLoader's after it: empty from the first or second on.
- **Two suspects are ruled out [tested]:** the pictures are as empty without our two changes to Apple's framework (`UVM_GFX_PAGES=1`, `UVM_GFX_MOVED=1`).
- **[guess]** What the failing pictures share is their size, 43 MB against Terminal's 3, and a VM that has worked before. A large surface then lies in many small pieces of memory instead of one. Whether the old driver or Apple's framework has a limit there isn't known.
- **`iconservicesagent` ends by signal 4 in 11.1 to 11.2.3 with 11.4's drivers**, never from 11.3 on. It makes icons. Signal 4 is what the kernel now sends for a pointer with a wrong signature, so this is the program that ended the whole VM in 0.0.67. **[guess]** 11.3 is the first macOS that signs the class pointers of Objective-C objects, and 11.4's files are made for that.

**The fourth round, in a session on the same Mac, 31 December 2026: both faults explained and cured [tested].** The guesses above about the pointer signatures and about large surfaces in many pieces were wrong.

- **The service that makes icons.** With the card, Core Image asks `MPSSupportsMTLDevice` whether MetalPerformanceShaders can use it. It is linked weakly, Recovery doesn't have that framework, and Core Image never looks whether the function is there. The call goes through a signed pointer that is 0, and an authenticated jump to 0 counts as a wrong signature on this chip: hence signal 4. A small program of ours that takes the crash's registers in the VM showed the empty place by name. Our change answers "no" in the place of the call, two instructions in the copy of the library cache on our disk (`CHANGE_SHADERS` in src/rules.h). Core Image then draws with its own shaders. The places are empty in 11.7.10 too, where no app of the test has come across them.
- **The empty windows.** Apple's driver counts how much memory pictures shared between programs have in use (`AppleParavirtMapperMemory`). Taking one into use adds its size **twice**, once by asking for the room and once more by itself. Letting it go takes it off once. So each use leaves the picture's size in the count for ever, though its memory is given back five seconds later. At a third of the VM's memory the driver answers every job of every program with "Insufficient Memory", which the window server keeps to itself. From then on nothing new shows, neither in the test's pictures nor on the VM's screen, until the VM ends. With 4 GB that is after 80 pictures of 17 MB, in a test program after one second. Big windows get there sooner, and a VM with more memory later. The same function in 27.3.1 has no second addition, so Apple has mended it since. Our change takes it out, one instruction in the VM's memory (`find_counted_twice` in src/loader.c; `CARD_COUNT=apple` or `UVM_VMM_SECURE=1` leaves it).
- **The test after it:** in all twelve versions Disk Utility, Startup Disk, Terminal, DiagsLoader and Safari, in one VM each, at the first try. Terminal's picture came 0.36 to 0.41 s after its start. The test notes "nothing in it" beside Startup Disk and beside DiagsLoader of 11.0.1 and 11.1, since a few words on a dark window are less than it asks for; the pictures, looked at, are complete.
- **Seen after it**, in 11.7.10 with 4 GB and the Mac's own 2056 x 1329 points at two pixels each: four of Recovery's apps, then windows up to the whole screen, all full in every picture. Before, all were empty from the first or second window on.

**The fifth round, Boot Test 0.0.70, 31 December 2026, the same Mac: every one of the 33 releases that Apple offers, from 11.0.1 to 11.7.11, passes with the drivers and without them.** Disk Utility, Startup Disk, Terminal, DiagsLoader and Safari at the first try, the small jobs in Terminal and Disk Utility, and 528 of 528 starts in turns. Language Chooser can't be tested in macOS 11, it waits for Apple's installer. The Mac was in use, its load 2 to 20.

With the drivers Terminal's picture comes 0.04 s later (the middle of the 33, -0.04 to +0.09), and scrolling takes 0.06 s of the window server's processor time instead of 0.19 (250 lines in Terminal). Each figure is the middle one of eight starts, with the fastest and the slowest:

| | From the VM's start to Terminal's picture, drivers on | Off | Scrolling, on | Off |
|---|---|---|---|---|
| 11.0.1 | 1.17 s (1.15 to 1.18) | 1.14 s (1.13 to 1.16) | 0.05 s | 0.16 s |
| 11.1 | 1.24 s (1.18 to 1.46) | 1.22 s (1.16 to 1.41) | 0.06 s | 0.22 s |
| 11.2 | 1.19 s (1.18 to 1.21) | 1.23 s (1.20 to 1.26) | 0.06 s | 0.18 s |
| 11.2.1 | 1.61 s (1.24 to 1.68) | 1.56 s (1.22 to 1.62) | 0.08 s | 0.19 s |
| 11.2.2 | 1.23 s (1.16 to 1.36) | 1.26 s (1.15 to 1.29) | 0.06 s | 0.21 s |
| 11.2.3 | 1.21 s (1.19 to 1.28) | 1.21 s (1.19 to 1.25) | 0.06 s | 0.19 s |
| 11.3 | 1.16 s (1.15 to 1.22) | 1.12 s (1.11 to 1.16) | 0.06 s | 0.19 s |
| 11.3.1 | 1.16 s (1.13 to 1.17) | 1.13 s (1.11 to 1.14) | 0.05 s | 0.21 s |
| 11.4 | 1.25 s (1.24 to 1.33) | 1.22 s (1.18 to 1.26) | 0.06 s | 0.22 s |
| 11.5 | 1.21 s (1.20 to 1.23) | 1.17 s (1.15 to 1.19) | 0.06 s | 0.19 s |
| 11.5.1 | 1.18 s (1.17 to 1.21) | 1.16 s (1.14 to 1.19) | 0.05 s | 0.21 s |
| 11.5.2 | 1.24 s (1.21 to 1.26) | 1.18 s (1.16 to 1.20) | 0.06 s | 0.23 s |
| 11.6 | 1.20 s (1.18 to 1.43) | 1.22 s (1.16 to 1.47) | 0.06 s | 0.20 s |
| 11.6.1 | 1.22 s (1.20 to 1.26) | 1.19 s (1.16 to 1.22) | 0.06 s | 0.19 s |
| 11.6.2 | 1.32 s (1.29 to 1.41) | 1.28 s (1.25 to 1.35) | 0.07 s | 0.23 s |
| 11.6.3 | 1.34 s (1.24 to 1.39) | 1.25 s (1.17 to 1.44) | 0.07 s | 0.18 s |
| 11.6.4 | 1.26 s (1.20 to 1.32) | 1.20 s (1.17 to 1.28) | 0.06 s | 0.21 s |
| 11.6.5 | 1.20 s (1.19 to 1.24) | 1.17 s (1.15 to 1.20) | 0.07 s | 0.20 s |
| 11.6.6 | 1.23 s (1.20 to 1.25) | 1.20 s (1.17 to 1.21) | 0.06 s | 0.20 s |
| 11.6.7 | 1.24 s (1.21 to 1.28) | 1.18 s (1.17 to 1.24) | 0.06 s | 0.18 s |
| 11.6.8 | 1.26 s (1.24 to 1.27) | 1.20 s (1.19 to 1.22) | 0.06 s | 0.18 s |
| 11.7 | 1.28 s (1.23 to 1.35) | 1.22 s (1.21 to 1.25) | 0.05 s | 0.18 s |
| 11.7.1 | 1.30 s (1.26 to 1.32) | 1.24 s (1.19 to 1.32) | 0.06 s | 0.18 s |
| 11.7.2 | 1.27 s (1.24 to 1.40) | 1.23 s (1.20 to 1.32) | 0.06 s | 0.18 s |
| 11.7.3 | 1.25 s (1.22 to 1.30) | 1.20 s (1.17 to 1.26) | 0.06 s | 0.17 s |
| 11.7.4 | 1.18 s (1.18 to 1.20) | 1.16 s (1.14 to 1.17) | 0.05 s | 0.19 s |
| 11.7.5 | 1.24 s (1.22 to 1.26) | 1.19 s (1.16 to 1.22) | 0.06 s | 0.20 s |
| 11.7.6 | 1.18 s (1.13 to 1.30) | 1.12 s (1.11 to 1.13) | 0.05 s | 0.20 s |
| 11.7.7 | 1.20 s (1.17 to 1.43) | 1.13 s (1.12 to 1.18) | 0.05 s | 0.17 s |
| 11.7.8 | 1.18 s (1.17 to 1.41) | 1.15 s (1.11 to 1.18) | 0.04 s | 0.18 s |
| 11.7.9 | 1.17 s (1.15 to 1.20) | 1.16 s (1.11 to 1.18) | 0.05 s | 0.16 s |
| 11.7.10 | 1.19 s (1.17 to 1.23) | 1.16 s (1.14 to 1.29) | 0.05 s | 0.18 s |
| 11.7.11 | 1.26 s (1.23 to 1.29) | 1.20 s (1.17 to 1.22) | 0.05 s | 0.18 s |

**11.3.1's cause, cured in 0.0.68:** our device tree gave the card and its mapper an interrupt of one number, where this interrupt controller takes two (`#interrupt-cells`). macOS reads that as no interrupt at all, the driver doesn't start, and the window server makes up a screen of its own. Apple's tree for 12.0.1 has 8 bytes there, of which our reader had shown only the first number, since the second is 0. The test then looked at the windows, which are there either way. Now it wants the line "macOS shows pictures on the graphics card", which our program writes when the VM's driver has shown its first picture.

**11.0.1's cause, half known:** the kernel ends with `Unsupported synchronous exception` [read: the places in the log, compared with the kernel's file on Linux]. A program made a processor exception of a class that the kernel doesn't know. **[guess]** It's class 0x1c, which processors with FEAT_FPAC raise for a pointer whose signature is wrong; an M1's processor lets the program run into a wrong address instead. In Apple's public sources macOS 12.3 is the first to handle it, with a remark that a VM can meet it on a newer Mac than its kernel knows. Since 0.0.68 the class goes where an unknown instruction goes, two bytes in the kernel's table of branches (`wrong_signature_ends_program`), checked on Linux in the kernels of all 13 releases of macOS 11 that Apple offers as images. So only the program ends, launchd writes down which, and the results show it. `UVM_SIGNATURES=stop` leaves the kernel as it is, and then its last words are in the VM's log. **Which program makes the wrong signature, and why, isn't known yet.**

What was seen before that: on 28 December 11.3 (5 starts) and 11.0.1 (4) with the two libraries as files, 11.2.3 (11) with the full library cache in their place, and the corners on 11.3 and 11.0.1. On 30 December 11.7.11 with its own full system's Metal file and the full library cache. All of these were Terminal, and with the lab's device tree.

### How fine the screen is

macOS 11's driver asks the device tree for `dot-pitch` in the card's node (`arm-io/gfx`, pixels per inch). Without it the window server takes a fine screen for a coarse one, and everything is half its size. The app sets 254 when the Mac's screen has two pixels for each point. **[tested]** on 11.7.11 on 30 December: 1512 x 982 points on 3024 x 1964 pixels, sharp and in the right size, picture looked at. 11.4's driver asks for it under 11.0.1 too: Terminal is sharp and in the right size there, picture looked at.

What it costs on 11.7.11, M5 Max, starts in turns: Terminal after 1176 ms with the card against 1113 with the plain screen. Four seconds of scrolling take 0.10 s of the window server's processor time instead of 0.40 to 0.44. (measured.md)

## The page of 28 December

All of it ran in test VMs only.

macOS 11.4 is the first release with a complete graphics driver for a VM on Apple silicon. This page lists every way to let 11.0.1 to 11.3.1 draw with the Mac's graphics chip: how far each got, what it changes, and which rule it breaks. Ways that failed stay in, with the reason.

How each statement is known: **[tested]** on Pedro's M5 Max; **[Linux]** built or run on Linux; **[read]** in Apple's own files, by names, sizes and which function calls which; **[guess]** none of these.

## Where it stands

| Way | 11.3, 11.3.1 | 11.1 to 11.2.3 | 11.0.1 | What it changes |
|---|---|---|---|---|
| 1. Add only the missing Metal file | **Draws with the graphics chip** [tested]; its screen needs a cure | Not enough, the kernel half is missing too | Not enough | One added driver |
| 2. All drivers of 11.4 on the release's own kernel | **Terminal on the screen, 9 of 9 starts** [tested on 11.3] | **Terminal on the screen, 11 of 11 starts** [tested on 11.2.3] | **Terminal on the screen, 10 of 10 starts** [tested] | Added drivers; two of Apple's shared drivers come from 11.4 |
| 3. 11.3's or 11.4's kernel under the older system | Not needed | Prepared, waits for the Mac | Prepared, waits for the Mac | The kernel is another release's |
| 4. The release's own Intel-type driver | Not needed | One base part exists for Intel only | One base part exists for Intel only | We'd write that base part |
| 5. A Metal driver of our own | Possible, very large | Possible, very large | Possible, very large | Two added drivers of ours |
| 6. An imitated iPad-type screen | No drawing with the chip | No drawing with the chip | No drawing with the chip | New hardware in our VM |
| 7. Today's helper | Works [tested] | Not tried here | Works [tested] | One program of ours |

**What I'd do:** way 2 for all of these releases. It works on 11.3, 11.2.3 and 11.0.1. It keeps each release's own kernel and libraries, borrows only drivers, and is one and the same change everywhere. Way 1 is the smaller step for 11.3 and 11.3.1, but it needs a cure of ours for 11.3's own driver, which 11.4's has from Apple. Way 7 stays the one that needs no other release.

### What I had wrong in the earlier version

- "11.4's drivers don't fit 11.0.1 to 11.2.3." They do, if the two shared drivers under them come along. Nothing else in the VM uses those two. [Linux]
- "The library IOGPU may have to be replaced." It writes the list of what a drawing uses in another way, but the records in it are the same: 64 bytes, up to six pictures each, with the same fields in the same places. [read]
- "17 of the screen's calls have other numbers." I had counted the filled places of a table that has gaps. 77 calls have the same number in 11.0.1, 11.2.3 and 11.3. Only seven of the ambient light sensor are gone, and one call hands over 628 bytes instead of 612. [read]
- "Apple left the Metal file out of 11.3 by mistake." The first three betas of 11.3 have it, the fourth no longer does. So it was taken out on purpose. [read]

## What a picture needs

1. **The kernel half:** a driver that talks to the Mac's graphics through our VM (`AppleParavirtGPUIOGPUFamily.kext`), with `AppleParavirtIOSurface.kext`, on two shared parts of Apple's: IOGPUFamily and IOMobileGraphicsFamily.
2. **The Metal half:** a file that programs load to use Metal (`AppleParavirtGPUMetalIOGPUFamily.bundle`).
3. **The compiler for shaders:** `libAppleParavirtCompilerPlugin.dylib`, in the library cache of the full system.
4. **A screen that the window server accepts.** The kernel half brings one. Without it, today's helper can show the picture that the graphics chip has drawn.

| | 11.0.1 | 11.1 to 11.2.3 | 11.3, 11.3.1 | 11.4 |
|---|---|---|---|---|
| Kernel half | no | no | yes, without one call | yes |
| Metal half | no | no | no (in betas 1 to 3: yes) | yes, 463 KB |
| Compiler for shaders | yes | yes | yes | yes |
| Libraries that the Metal half asks for | all | all | all | all |
| Shared kernel classes that another shape would break | 0, if both shared parts come along | the same | 0 | |

All [read].

### Other kernels, debug kits and betas

| Where | Kernel half | Metal half |
|---|---|---|
| The system disks of 11.0.1 to 11.2.3, from which every kernel of theirs is made (M1 and developer kit) | no | no |
| The system disks of 11.3 and 11.3.1 (M1 and VMs) | yes | no |
| 33 of Apple's debug kits, from the first beta of 11.0 to 11.4 | no, nor any kernel for VMs [read on Pedro's Mac] | no |
| 11.0 beta 3 | no | no |
| 11.3 beta 1 | yes, 252 KB, with the screen in a driver of its own | **yes** |
| 11.3 beta 2, beta 3 | yes, 291 KB | **yes** |
| 11.3 beta 4 to beta 8 | yes, 291 KB | no |
| 11.4 beta 1 | yes, 295 KB | yes |

[read] Apple still serves all of these betas as whole updates. The first beta's kernel half was built against the new shared parts already, so it fits the older releases no better. [Linux]

## 1. Add only the missing Metal file: 11.3 and 11.3.1

- **Tried:** 11.4's Metal file in 11.3's system, with 11.3's own kernel, drivers and full library cache.
- **How far:** Metal offers the graphics chip, and filling, compiling, computing and drawing with blending give the right results. [tested on 11.3] The screen first stayed black.
- **Why the screen stayed black:** 11.3's driver never wakes whoever waits for the graphics chip. Each wait lasts its limit of one second. So the screen appears after the window server has looked for it. 11.4's driver has the missing call. [read, tested] With that call added in the VM's memory, the window server opens the screen. [tested]
- **Two changes to our copy of the file:** its name for the shader compiler is that of 11.4, and 11.3 has the compiler under another name. Apple's signature no longer covers that one text, which matters only with the checks on each page switched on.
- **Kind:** driver. **Rule it breaks:** pieces of one release in another.
- **A picture on the screen with 11.3's own drivers** needs two more changes of ours [tested]: the number of a task in one message to the Mac's graphics (11.3's driver sends 1, the Mac takes only 0 there), and a property that keeps the window server from presenting its empty picture. With both, 6 of 8 starts show a picture. Way 2 needs neither and shows one in every start.
- **Left:** nothing, if way 2 is chosen.

## 2. All drivers of 11.4 on the release's own kernel

- **Tried on Linux:** the kernels of all eight releases from 11.0.1 to 11.3.1, each joined with four drivers of 11.4: IOGPUFamily, IOMobileGraphicsFamily, AppleParavirtIOSurface and AppleParavirtGPUIOGPUFamily. All join and are placed in memory without a missing name. [Linux] 11.3's four drivers join as well.
- **One gap:** IOSurface of 11.0.1 to 11.2.3 lacks a function that only the hardware cursor asks for. Four instructions of ours answer it.
- **What it replaces:** IOGPUFamily and IOMobileGraphicsFamily, the shared bases for graphics chips and screens. In a VM only these drivers use them. IOSurface, on which 34 other drivers rest, stays the release's own.
- **How far on the Mac** [tested]: Terminal, drawn by the graphics chip, on Apple's own screen and without the helper. The window's corners were black, as on 11.7.11, so that isn't caused by the borrowing; the cure is below.

  | From the click to Terminal's first picture | First start | Later starts | Starts that worked |
  |---|---|---|---|
  | 11.3 (20E232) | 2.41 s | 1.52 to 1.53 s | 9 of 9 |
  | 11.2.3 (20D91) | 3.53 s | 3.03 to 3.10 s | 11 of 11 |
  | 11.0.1 (20B29) | 3.86 s | 2.97 to 3.08 s | 10 of 10 |

  In these starts, and in the ones with two added files below, the Mac compiled all shaders anew each time. With the shaders kept, as our app does, 11.3 takes 1.10 s.

- **Needed besides the drivers:** the older library hands over 612 bytes for a new picture. The newer driver takes only 628, so 25 instructions of ours lengthen the older record. Before that, each new picture on 11.2.3 was refused; with it, they go through. [tested] On 11.2.3 one switch of Apple's own is set: QuartzCore judges by the chip's number that pictures may be compressed, and 11.4's Metal file refuses the kind it then asks for. `CAEnableFramebufferCompression` and `CAEnableIOSurfaceCompression` set to false in the system's preferences cure it, with no code changed. 11.0.1 probably needs it too. [guess]
- **The empty picture for screens that save power** is left out here too, since the VM's screen would show it. 20 starts without a black screen. [tested]
- **Speed:** the Mac's graphics chip draws, as on 11.4 and later. 
- **Why 11.0.1 took twice as long as 11.3:** its kernel is made for the A12Z and asks for that chip's own registers 3.2 million times in 6 s, each time leaving the VM. 11.3's asks four times. With the busiest registers kept inside the VM, 11.0.1 needs 1.60 to 1.67 s with the card instead of 3.0, and 1.02 s instead of 2.41 with the helper. [tested]
  Nothing of another release is involved, and it can be switched off. It should help 11.1 to 11.2.3 and 11.4 to 11.7 as well; 11.7.11 went from 2.34 to 1.04 s with the helper.
- **The black window corners:** a rounded corner needs the color that's already behind the window. macOS asks the card whether a shader may read the picture that it's drawing on. Metal's own answer in 11.0.1, 11.3 and 11.4 is a fixed no, and the VM card's file has no answer of its own; 12's file has one. [read]
  So the window server falls back on a way made for Intel Macs, which does nothing on Apple silicon. With the answer yes, given by a small library of ours in the window server, the corners are right on 11.3 and 11.0.1. [tested]
  Cleaner is the card's own file, which we change anyway: one pointer and one instruction, 4 bytes, turn an answer that repeats Metal's own no into the missing yes. Every other answer stays the same. [Linux] On the Mac it cures the corners of 11.3 and 11.0.1 without our library, and Terminal opens as fast as before (1.07 s and 1.08 s, 3 starts each in turns). [tested]
  11.7.11's own file takes the same change, but nothing has been drawn with it yet.
- **Kind:** two added drivers and two in place of Apple's older ones. **Rule it breaks:** pieces of one release in another.
- **Left:** one start each of 11.1, 11.2 to 11.2.2 and 11.3.1. A VM that stalls when 11.2.3's window server is ended by hand.

## 3. 11.3's or 11.4's kernel under the older system

- **Idea:** 11.3.1's kernel for VMs with all its own drivers, and only the system above it from 11.2.3 or 11.0.1. Nothing has to be joined by us.
- **How far:** prepared, not run yet.
- **Rule it breaks:** "one macOS release per VM", the plainest break of all these: the kernel is what most of a release's behavior comes from. Such a VM says little about how 11.0.1 behaves.
- **Good for:** a quick answer to whether the older libraries work with the newer drivers.

## 4. The release's own Intel-type driver

- **Find:** 11.0.1 to 11.3.1 already hold a second graphics driver for VMs, built for Apple silicon too: `AppleParavirtGPU.kext` and `AppleParavirtGPUMetal.bundle`. Intel VMs use it. [read]
- **Why it doesn't start:** both rest on an older shared part, `IOAcceleratorFamily2`, and its kernel driver is built for Intel only (971 KB) in 11.0.1, 11.2.3 and 11.3. The library that belongs to it is there for Apple silicon. [read]
- **What it would take:** that kernel part written by us for Apple silicon, from the names it has to offer and the Intel version's behavior. Months. [guess] Our VM would also have to offer the graphics card as Intel VMs see it.
- **Its charm:** every file of Apple's in the VM would be the release's own. **Rule it breaks:** none.

## 5. A Metal driver of our own

Three forms, from small to large:

- **Our kernel half under Apple's Metal half.** Apple's kernel half has about 640 functions. With way 2 working there is no reason for it.
- **Both halves ours, passing Metal's calls on to the Mac's Metal.** The system's own library MetalSerializer turns Metal's calls into a stream, in every release since 11.0.1, and Apple's Metal half is built on it. Ours would have to fill in all of Metal's device interface. Months. [guess]
- **Metal in software.** I found no complete one in macOS. The part named MTLSimImplementation, in every release, is the receiving end for iPhone simulators and passes their drawing on to a real Metal device, so it needs one below it. [read by name; its use is a guess] It could serve as a pattern.

**Rule it breaks:** none. The A12Z's own graphics chip imitated under Apple's unchanged driver would be the last form. That chip has no public description, its driver loads a program of its own into it, and it would have to run shaders in the A12Z's machine language. I'd call it out of reach. [guess]

## 6. An imitated iPad-type screen

The kernel for 11.0.1 to 11.2.3 is that of Apple's developer kit with an A12Z, the iPad Pro's chip. Its screen driver, `AppleMobileDispH11G.kext`, is in every release from 11.0.1 to 11.4 (1.2 MB). Our VM would play the hardware it expects. Nothing of Apple's changes, and no other release is involved.

What the driver expects, from the developer kit's own device list and from the driver [read]:

- **Registers:** one block of 3 MB and five small ones, for the screen's controller. 946 of the driver's 4379 functions deal with writing them, partly through a list that the hardware fetches by itself.
- **Memory translation:** a DART of the T8020 kind with two separate users, one for pictures and one for that list. We already imitate Apple's interrupt controller and PCI port for this kernel, but not yet a DART for a screen.
- **Interrupts:** nine for the controller, one for the DART, one for the plug.
- **Power and clocks:** four power switches and two clocks.
- **A second processor inside the controller.** The driver loads two programs of Apple's into it, for timing and for colors, and then talks to them through mailboxes: 285 functions. We would have to play those programs, not only the chip. There are settings to force a "normal mode" and a line that says "disabling M3". Whether a picture is possible without the second processor is open.
- **A plug:** a DisplayPort link. The driver has a stand-in for it, switched on with the start argument `iomfb_video_if_stub`, so this part can probably be left out. [guess]

What it would give: no drawing with the graphics chip, only a screen. The window server hands over finished pictures itself, with a signal for each, so no helper and no extra copy inside the VM. Drawing still happens on the processors, because no Metal driver comes with it. [read]

**Size:** the largest piece of hardware imitation in the project so far. Our PCI port and interrupt controller together are a small part of it. [guess] The largest unknown is the second processor. The registers have no public description for this chip. Asahi Linux describes the later M1's, which works in another way, with a much larger program on its second processor.

**11.3 and 11.3.1** hold the same driver but run on Apple's kernel for VMs. There it would need its device description added too. [guess] They don't need it, since they have Apple's own VM screen.

**Upkeep:** the driver changed little between 11.0.1 and 11.4 (by size), so one imitation could serve all. [guess]

## The helper and the graphics card, side by side

**The helper wasn't faster: our test was unfair to the card.** Before a program can draw with the card, the Mac's own Metal has to compile its shaders, the small programs for the graphics chip. Our app keeps the result, 0.45 MB per release, from the first start on. The scripts of our tries threw it away before each start.
So the 1.5 s of the first tries, and all figures with the card further up on this page, include compiling every time. With the shaders kept, the card costs 50 ms more at the start. Once an app runs, the card wins.

**Start:** macOS 11.3, from the click to Terminal's first picture, both VMs on recovery's library cache, 6 starts each in turns, the first round left out [tested]:

| Middle of the starts, ms | Helper | Card, shaders thrown away | Card, shaders kept |
|---|---|---|---|
| **Click to first picture** | **1048** | **1539** | **1099** |
| VM's start to its first answer | 59 | 121 | 71 |
| of it: making the card on the Mac | none | 64 | 12 |
| launchd and window server | 112 | 116 | 116 |
| The app opens its first window | 815 | 938 | 843 |
| The window's picture is on the Mac | 65 | 373 | 68 |

- **Compiling is 440 of the 490 ms** between the helper and the card with nothing kept: 52 while the card is made, 95 before the first window, 305 before the first picture. These are parts of different starts, so they add up only roughly.
- **50 ms remain** with everything kept: 12 for making the card, 28 up to the first window, the rest is within the spread. Another 26 ms come from the kept list of files to read ahead.
- **The size of the screen costs nothing at the start:** 1102 ms at 1920 x 1080 and 1095 ms at 3024 x 1964.
- **Not split:** how much of the 95 ms before the first window is the VM's own compiler service.
- **For the product:** the very first start of a release still compiles, once per Mac. Shaders are compiled for the Mac's chip and its macOS, so they can't come ready-made in an image. [guess]

**At work:** Terminal with 200 x 60 characters. The helper's screen has 2.1 million points, the card's 5.9 million, nearly three times as many [tested]:

| | Helper | Card |
|---|---|---|
| A flash of color, from the text to the picture on the Mac | 60 to 68 ms | 42 ms |
| Scrolling: pictures per second | 25 | 25, since Terminal draws no more often |
| Scrolling: processors that the VM takes | 0.82 | 0.21 |
| Window server's processor time for 4 s of scrolling | 2.6 s | 0.08 s |
| Window moved 100 times a second: pictures per second | 49 | 59 |
| the same: processors that the VM takes | 0.96 | 0.29 |

**Why:** with the helper, the VM's processors draw every point and then copy the picture. With the card, the Mac's graphics chip does both, and the VM only says what to draw. That needs preparation (a device, shaders), which is what the start pays for. The window was moved by Terminal's own command, not by the mouse.

Every figure of these tables is one Mac, one evening, with other programs running.

## 7. Today's helper, no graphics chip

A program of ours in the VM asks the window server for its picture and copies it to a plain screen (Apple's `AppleVirtualGraphics.kext` and a simple device of ours). Terminal opens 1.3 s after the click on 11.3 and 2.3 s on 11.0.1, Safari 1.9 s on 11.3. [tested]

- **Changes:** Apple's own driver from the same release is added. Two notes that the kernel writes about its text screen are left out, because they stop it once the screen is opened. One program of ours runs in the VM.
- **Speed:** drawing with the processors, plus the copy. Measured on 11.3, one session per case [tested]:

  | From macOS's report of a change to the finished copy | ms |
  |---|---|
  | Typing | 1.4 to 3.2 |
  | Scrolling a normal window | 2.0 to 2.1 |
  | Scrolling a 230 x 70 window (1.64 million pixels) | 8.9 to 9.6, of which 7.2 to 7.6 is asking macOS for the picture and 1.2 our copy |

  Typing is done 13 ms before the moment at which macOS itself means to show it, the large scroll at worst 3.6 ms after it. The normal window shows 24 to 26 pictures a second, the large one 22. Not compared with a newer macOS yet.
  In about 5 s of large scrolling the window server used 2.44 s of processor time, Terminal 0.21 s and the helper 0.17 s. Making the extra picture is part of the window server's share: at 22 pictures a second and 7.4 ms each, up to about 0.8 s. [calculated, an upper limit] The rest is the drawing itself, which only a Metal driver takes away.
- **A fault that's closed:** with 2 to 6 processors, the window server of 11.0.1 and 11.3 stopped for good after 1 to 3 s of scrolling. It was Apple's own fault in how work is handed out (libdispatch), fixed by Apple in macOS 13. With the same bit changed in the VM's copy, 17 of 17 runs stay alive. [tested]
- **Apps:** no Metal. The size is fixed at 1920 by 1080 points.
- **Security checks:** unchanged. The helper can see the whole screen, as a screen recorder can.
- **Upkeep:** ours, small.

## Only the missing libraries instead of the full library cache

A library cache is one file that holds nearly all of the system's libraries. Our VMs start from recovery, whose cache is small. Metal needs two libraries that it lacks, so the tries so far used the full system's cache.

**What's missing: two libraries, 0.2 MB together.** The same two in every release [read]:

| | 11.0.1 | 11.1 | 11.2.3 | 11.3, 11.3.1 | 11.4 |
|---|---|---|---|---|---|
| `libAppleParavirtCompilerPlugin.dylib`, the compiler for shaders | 17 KB | 17 KB | 17 KB | 17 KB | 17 KB |
| `MetalSerializer`, which turns Metal's calls into a stream | 169 KB | 169 KB | 169 KB | 173 KB | 173 KB |
| Recovery's cache | 592 MB | 603 MB | 603 MB | 599 MB | 599 MB |
| The full cache | 2238 MB | 2293 MB | 2296 MB | 2358 MB | 2360 MB |

Everything else that the Metal file, these two and the libraries under them ask for is in recovery's cache. A name that a program builds only while it runs could still be missing. [guess, the try on the Mac shows it]

### Way A: two files beside the cache

Both libraries are only in the full cache, in the form that the cache gives them. The program `compat/arm64/old/lift.c` turns them back into ordinary library files, on the user's Mac and from Apple's own cache. What the cache had changed, and what is put back [read in Apple's public source of dyld, and in the files]:

| In the cache | In the file |
|---|---|
| Code and data lie in separate regions, hundreds of MB apart | Next to each other, and every reference from code to data adjusted |
| Pointers to other libraries are plain addresses | Names again, looked up in the export lists of the libraries they come from. Signed pointers keep their kind and number |
| The list of pointers belongs to the whole cache | A list of the library's own, in the form that 11.0's dyld reads |
| Names of Objective-C methods, classes and types lie in one shared place | Own copies |
| Code loads a method's name directly | It loads it through the library's own table again |
| One shared copy of each Objective-C protocol, method lists sorted in advance | Own protocols, lists marked as not sorted |
| Tables for errors and unwinding point across the regions | Adjusted |
| One signature for the cache | A signature of ours, whose checksum joins the VM's list of trusted files |

- **How far:** made for every release from 11.0.1 to 11.3.1 (84 KB and 285 KB as files). Each pointer, call, method list and text was compared with the cache, and three of LLVM's readers take the files. [Linux] **On the Mac they do instead of the full cache** [tested], with 11.4's drivers and Terminal on Apple's own screen:

  | Click to Terminal's first picture | First start | Later starts | Starts that worked | System disk |
  |---|---|---|---|---|
  | 11.3 | 2.34 s | 1.55 to 1.61 s | 5 of 5 | 2.12 GB instead of 3.88 |
  | 11.0.1 | 2.10 s | 1.60 to 1.63 s | 4 of 4 | 2.09 GB |

  With the full cache 11.3 took 1.52 to 1.53 s in earlier starts, not in turns, so the files cost at most about 0.05 s.
- **What the check on Linux had missed:** the first files loaded, but 11.4's Metal file then crashed. A library's list of its own names counts places from its head, and we had moved the data without moving those. Our check had compared the list with the cache's and found it "the same", which was the fault. The Mac showed it, and the check looks at the moved places now. With that, both libraries of 11.0.1, 11.1, 11.2, 11.2.3, 11.3 and 11.3.1 pass on Linux (run 52220936688).
- **Is it Apple's code, unharmed?** Three checks, each proving something else:
  1. *What we read is what Apple signed.* Every 16 KB page that the program reads (307 to 313 for both libraries) matches the cache's own list of checksums. That list's checksum is in the trust list of Apple's restore image. 0 wrong on 11.0.1, 11.2.3 and 11.3. [Linux]
  2. *What we write means the same.* `compat/arm64/lifted.py` reads the finished file and the cache by itself, without the program's own reading, and compares them word by word: 32 and 213 names, 1633 to 1646 loads of a method's name, 634 methods. All agree. [Linux] Since 30 December every release is compared, all 33 from 11.0.1 to 11.7.11, in the same run that makes the list of checksums (`rig/card.py`): all agree.
  3. *It's always the same file.* The same cache gives the same bytes, so our list can hold one SHA-256 for each file and release, and a file that differs is refused.

  What none of them proves: that nothing outside these two was changed by us. The file is Apple's code in a form that Apple never shipped, so Apple's signature can't cover it. Ours does.
- **The full cache needn't be downloaded.** Both libraries together need 5 MB of it. Apple's image is packed in larger pieces, so 36 to 97 MB would be fetched, not gigabytes. [Linux, counted, not built]
- **Changes for the system:** two files on the VM's disk, at the paths where dyld looks for them anyway. No file of Apple's is altered. The code is Apple's, the file around it ours.
- **Rule it breaks:** none by itself. Both libraries come from the same release as the rest.
- **What it saves:** about 1.7 GB on the disk of each release, and no second library cache to fetch, prepare and keep.
- **What it costs:** the two aren't shared between programs like the cache's libraries, and dyld links them at each program's start. For 0.2 MB I expect well under a millisecond. [guess]
- **Other programs** that need more of the full system, like Safari, still want the full cache.

### Way B: joined into recovery's cache

One file as today, with the two libraries inside. Not built. Field by field, from Apple's public source (`dyld_cache_format.h` and the cache builder of dyld-832):

| Part of the cache | What it would take |
|---|---|
| **Regions** | Five: code, three for data, and lists. Each is one unbroken piece of file and of addresses, and the next begins right after it. Room exists only in the last page of each (at most 16 KB), and at the end of the file. So the two get regions of their own at the end: one for code, one or two for data. dyld maps whatever the table of regions lists, up to eight. The kernel's call takes that many too |
| **Table of libraries** | Two more entries of 32 bytes, and their paths. It's followed directly by other data, so it moves to the end |
| **Lookup by path** | A tree of all paths, built anew |
| **Ready-made descriptions (`ImageArray`)** | One for each library, with numbers instead of names. dyld uses them before it looks at the library itself. Two more, and the header of the list. This is the part with the least description, and the hardest [guess] |
| **Export lists** | Each library's own, copied |
| **Pointers to other libraries** | Plain addresses in recovery's cache. They're looked up once, by us |
| **Objective-C** | Tables of all method names, classes and protocols: hash tables whose size and form fit exactly their content. All three built anew, or the two libraries marked as "not prepared", which way A does anyway |
| **List of pointers** | One per data region, for sliding the cache. New ones for the new regions |
| **Signature** | One checksum for each 16 KB page and one over all of them. New ones for the new pages, and the total for the trust list. We do this already for our own changes |
| **Checks at the start** | The file's identifier, the size of the shared region, and the largest slide (it shrinks by the added size) |

Two weeks or more, most of it for the ready-made descriptions and the Objective-C tables. [guess] It would save nothing over way A but the linking of 0.2 MB.

**Apple's own cache builder** is public in dyld-832 and could make a small cache from ordinary library files. We don't have those: macOS 11 ships its libraries only inside caches. So each of the 580 would first have to be turned back as in way A. Way A's program refuses what it doesn't understand, and larger libraries hold forms that these two don't, like Swift's. The builder also needs Apple's internal Objective-C headers to compile. Possible, but far more work than the two files. [read; the effort is a guess]

### Way C: the full cache with holes

The full cache stays as Apple made it, with Apple's signature, and the parts that nothing in recovery uses become empty space on the disk. Recovery's libraries and all that they need are 868 to 886 libraries of the full cache, 788 to 822 MB. [read] Less work than way B, but five times what way A adds to recovery's cache is not a saving. It would be the choice if programs need much more of the full system.

### Is recovery's cache always a part of the full one?

No, but nearly. Compared by name and by the build ID of each library [Linux]:

| | Libraries in recovery's | The same build in the full one | Another build | Only in recovery's |
|---|---|---|---|---|
| 11.0.1 | 576 | 574 | 0 | AOSUILite, RecoveryOS |
| 11.3 | 579 | 577 | 0 | AOSUILite, RecoveryOS |
| 11.6 | 580 | 578 | 0 | AOSUILite, libemptyRecovery |
| 12.0.1 | 615 | 612 | 0 | AOSUILite, libemptyRecovery, the font list for the recovery system |

13 to 27 follow: Apple packs their caches in ways that our Linux reader can't open, so they're compared on Pedro's Mac.

So a VM with the full cache in place of recovery's lacks these two or three. AOSUILite belongs to signing in with an Apple ID. [guess by its name] And since all shared libraries are of the same build, a library from the full cache fits recovery's.

### Other tools, and other places

- **Tools** that take libraries out of a cache: ipsw, dyldextractor, dylex and Apple's own dsc_extractor. They make files for reading, not for loading; dyldextractor says so itself. moraea/dsce, which OpenCore Legacy Patcher uses, makes loadable ones from macOS 12 on for Intel. It calls Apple silicon "unlikely" and names no licence, so only its description was read. It lists the same steps that our table above does, apart from signed pointers.
- **Loose copies at Apple:** 146 kinds of small packages in Apple's update catalog for macOS 11 hold neither library as a file. One, the command line tools' SDK, has a list of MetalSerializer's names for linking, without the code. On the system disks of 11.0.1, 11.2.3, 11.3 beta 1, 11.3 and 11.4 the two folders where they belong are there, but empty of code: both exist only inside the full cache.

### Does the full cache slow anything down?

A little. 11.3 with the helper, two disks alike but for the cache, in turns, ten starts each after two [tested on Pedro's Mac], medians:

| | Recovery's cache (599 MB) | Full cache (2358 MB) |
|---|---|---|
| Click to Terminal's first picture | 961 ms (943 to 1006) | 994 ms (940 to 1012) |
| From the VM's start to the first answer | 55.5 ms | 66.5 ms |
| Terminal's start to its window | 719 ms | 722.5 ms |
| Files kept in memory | about 430 MB | about 730 MB |
| Files read ahead | 251 MB | 402 MB |

So it costs about 33 ms at the start and 300 MB of memory for files. Drawing and the app itself take the same time. Size on disk is the larger price.

### What 11.4's caches have that the older ones lack

- **11.3 to 11.4** (full system): three more libraries, of which one belongs to graphics: the compiler for shaders under 11.4's new name. In QuartzCore 12 more functions, all for the origin of the cursor's picture and for logging. In SkyLight 6, none for drawing. Nothing in Metal or IOGPU.
- **11.2.3 to 11.4:** IOSurface gets the call for the picture's origin, IOMobileFramebuffer two new calls (a brightness limit and debug information), IOGPU a new way to write the list of what a drawing uses, QuartzCore 96 functions, mostly for brightness, white point and notices from the screen.
- **Recovery's caches:** 11.4's lacks the same two libraries as the older ones.

So nothing that drawing needs came with 11.4's libraries. What was missing is in the drivers. [read]

## How it would show to the user

Proposed on 28 December for ways 1 to 3, before the decision, and still the plan for the uvm tool's manifest and `inspect`. "Off by default" no longer holds.

- **Off by default.** Without the lines below, 11.3 starts as pure 11.3, with way 7. If a program then finds no Metal, nothing is switched on by itself.
- **On in the manifest,** spelled out per piece and release:

  ```yaml
  from: recovery:11.3
  borrow:
    graphics: "11.4"
  ```

  or for one VM: `uvm run --borrow graphics=11.4 …`. Any pair that isn't on our tested list is refused, with the list.
- **One line at each build and start:** `Note: this macOS 11.3 uses the graphics driver of macOS 11.4, as uvm.yaml asks.`
- **In `uvm inspect`,** each piece with its origin:

  ```
  macOS:     11.3 (20E232), not pure
  Borrowed:  AppleParavirtGPUMetalIOGPUFamily.bundle
             from macOS 11.4 (20F71), driver, sha256 …
             reason: 11.3 has no Metal driver for a VM
             (one such entry for each borrowed driver)
  ```

  and in `uvm images` a mark behind the version: `11.3+graphics-11.4`.
- **Inside the VM,** a text file with the same list in our own folder, so that a bug report from the VM shows it. macOS's own version number stays 11.3.
- **In a pushed image:** the image's settings and an annotation hold the list: name, release, build, hash and kind. Apple's file itself is never pushed. Whoever runs the image fetches it from Apple on their own Mac, and its hash is checked. `uvm pull` and `uvm run` show the line above for such an image, and `--no-borrow` refuses it.

## In which order I'd test

| # | Question | Test | State |
|---|---|---|---|
| 1 | Does 11.4's Metal file draw on 11.3? | Metal off screen | **Yes** |
| 2 | Do 11.4's four drivers give 11.3 a screen as well? | Way 2 on 11.3, Terminal without the helper | **Yes, 9 of 9** |
| 3 | Do the older libraries work with the newer drivers? | Way 2 on 11.2.3, then 11.0.1: Metal off screen | **Yes, both** |
| 4 | Does their window server draw to 11.4's screen? | The same VMs, Terminal without the helper | **Yes: 11.2.3 11 of 11, 11.0.1 10 of 10** |
| 5 | If 3 fails: is it the kernel or the library? | Way 3 with 11.2.3 | Not needed |
| 6 | Do two added libraries replace the full library cache? | Terminal on 11.3 and 11.0.1 with recovery's cache | **Yes, 9 of 9** |
| 7 | Same on 11.1, 11.2 to 11.2.2 and 11.3.1? | One start each | After 4 |

## Sources

Apple's restore images and whole updates, on Apple's server: drivers, library caches and the developer kit's device list (names, sizes and behavior only, compared on Linux with `compat/arm64/half11.py`, `calls11.py`, `table11.py`, `diff11.py`, `numbers11.py`, `slices11.py` and `gfx11.py`). Apple's public source of libdispatch. The debug kits were listed on Pedro's Mac. Asahi Linux's public notes on the M1's screen, read and not copied. Earlier page: [apple-silicon-windows-11.md](../apple-silicon-windows-11.md).
