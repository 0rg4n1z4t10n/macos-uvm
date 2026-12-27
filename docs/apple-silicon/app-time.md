# Where an app's own time goes

Apps on 27.3.1 with everything kept, 27 December 2026, the owner's M5 Max, power mode unknown. Every processor of the VM was looked at 2,170 times a second in one start of 0.0.42's code, and each look was given to the first group below whose functions were on the stack. One start, so take a millisecond or two either way.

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

## Disk Utility

Not looked at yet.
