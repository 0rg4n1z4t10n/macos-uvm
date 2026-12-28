# Where an app's own time goes

Apps on 27.3.1 with kept graphics programs and files read ahead, but still without kept sandbox rules, 27 December 2026, the owner's M5 Max, power mode unknown. Every processor of the VM was looked at 2,170 times a second in one start of 0.0.42's code, and each look was given to the first group below whose functions were on the stack. One start, so take a millisecond or two either way.

## Web Browser: 0.70 s from the click

| From the click | What |
|---|---|
| 0 to 0.33 s | the Mac's side, the kernel, launchd, the window server. The app's program starts at 0.33 s |
| 0.33 to 0.70 s | the app: 172 ms of work, the rest is waiting for others |

The app's work:

| ms | What | What a general cut would need |
|---|---|---|
| 32 | Reading the window and its menus from the app's storyboard (`NSStoryboard`, `NSNib`) | Nothing we may touch: it's the app's own content |
| 25 | The list of keyboards (`TISCreateInputSourceList` in HIToolbox): a layout is translated from its XML text, and folders are searched for input methods | A file. `CacheFMMapData` in CarbonCore is macOS's own cache for this list, and it's built anew in each app. Tried and left out: Terminal writes the file, a new VM takes it only if four folders keep their dates, and then Terminal (1056 ms against 1050) and Disk Utility (744 against 758, within the spread, 9 starts each) are no faster. Web Browser may not read it, because of its sandbox |
| 19 | SwiftUI making the start page | Nothing: the app's own content |
| 17 | First calls of Objective-C and Swift methods, which are looked up by name | Apple does the same on every Mac |
| 16 | Signing in with the window server, Launch Services and Apple events | Partly waiting for services, see below |

Then menus and accessibility 12, the toolbar 11, opening libraries 10, sending the picture to the window server 8, logging 7, all else 16.

The waits of 5 ms and more add up to 117 ms. The largest is 35 ms right before the first real picture, while the window server draws. The others are 6 to 17 ms each: WebKit's libraries while its helper starts, logging's settings (21 ms in two parts, in every app), Launch Services, the Caps Lock key's state.

A faster guest screen and WebKit's own kept rules were tried and gave nothing ([kept.md](kept.md)).

### The size of the screen

The bigger the Mac's screen, the bigger the VM's, and so the pictures that its window server puts together. Web Browser with all kept things, in turns on an M5 Max (27.3.1, code of 0.0.43, 10 starts each, load about 5, power mode unknown): middle 701 ms (686 to 714) with 1512 x 982 points, 721 ms (699 to 742) with 2056 x 1329, both at two dots per point. Nearly all of the 20 ms are between the app's start and its first window. The kept files grow when somebody uses the browser (11.1 MB after a day against 6.8), but that costs nothing: 715 against 713 ms in turns, 8 starts each.

## Disk Utility

0.75 s from the click with kept rules, 0.83 in this sample without. The app's program starts at 0.32 s and does 176 ms of work until the picture:

| ms | What |
|---|---|
| 78 | Reading the window from the app's nib file and laying it out, all views of it |
| 15 | First calls of Objective-C and Swift methods |
| 14 | Sending pictures to the window server |
| 14 | Signing in with the window server, Launch Services and Apple events |
| 13 | Rules for the layout (`NSISEngine`) |

Then SwiftUI 11, menus 8, opening libraries 7, logging 7, the toolbar 3, all else 8. Nearly all of it is the app's own content, so nothing general is to be won inside the app.

It waits 172 ms in pieces of 5 ms and more: 31 for its sandbox rules (gone since they're kept), 36 right before the first picture while the window server draws, the others 6 to 20 each.

## Before the app's program starts

From 0.1 to 0.34 s no processor of the VM is idle: 640 ms of kernel work and 340 ms of programs, on four processors. The kernel's work in that time, by who caused it:

| ms | Who |
|---|---|
| 158 | `uvm-ahead`, our own reader of macOS's files. Now it has the kernel read them without a copy ([kept.md](kept.md)) |
| 62 | the kernel itself |
| 48, 47 | launchd and the next program in line |
| 38 | `init_featureflags`, which runs beside the others and holds nobody up |

By kind: about 110 ms go to the interrupt controller, 47 to telling our side about disk requests and waiting for the small ones, 75 to waiting for locks. Six or eight processors in place of four didn't make a start shorter ([measured.md](measured.md)).
