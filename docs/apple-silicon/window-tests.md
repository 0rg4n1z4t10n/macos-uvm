# End-to-end tests for VM apps in Mac windows

Collected from the owner's tests of boot test 0.0.11 on an Apple M5 Max (macOS 26.7.2, guest 27.3.1, 2026-12-25).
The logs, screenshots and photos are kept outside the repository.

Status in 0.0.11: **works**, **broken**, or **missing** (not built yet). The last column holds what a later build changed, or is meant to change until it has been run. "Cause" says whether it is confirmed or suspected.

## Start and picture

| # | Test | Expected | 0.0.11 | 0.0.12 to 0.0.14 |
|---|---|---|---|---|
| S1 | Start Terminal, touch nothing | The first real picture shows within 1 s of the guest's first window (about 3 s after the start) | Broken: window at 2.7 s, picture at 31.3 to 31.5 s in every start. The guest makes no picture for its display until 30 s after the window server is up; Terminal is already drawn inside and gets keys. Suspected, from the code of SkyLight: the window server waits for word that its first picture was shown, never gets it, and drops it after 30 s (`display_present_skipped_present_check`) | Still 30 s in 0.0.14 (31.2 to 36.7 s, always 30 s after the window server's start). **Cause found in the running VM:** the window server waits for the call that `loginwindow` makes, and only a timer of 30.0 s ends that. With the call made by our helper the first picture came 1.2 s after its start (2 of 2). Built into 0.0.15, not run |
| S2 | Start Terminal, click and press a key at 5 s | Same time as S1 | Broken, same 31.5 s: input doesn't matter | As before |
| S3 | Start, stop at 10 to 15 s | Clean stop, no leftover process | Stops; leftovers not checked | As before |
| S4 | Run any drawing test for longer than 35 s | It can tell a late picture from none | The old test stopped at 26 s and reported a failure | Fixed, not run: draws again after the 35th second |

## Drawing

| # | Test | Expected | 0.0.11 | 0.0.12 to 0.0.14 |
|---|---|---|---|---|
| D1 | Terminal's text, colors and cursor | Same as in the guest | Works | As before |
| D2 | Terminal's title bar | Opaque, with the title | Broken: see-through, no title | Works in 0.0.14, title text included. Two causes: blurred parts need the graphics card in a process of its own at its newest level (0.0.13: blurred, but without color), and programs got the light look, of which recovery has no files |
| D3 | Terminal's translucent body over another window | What's behind is blurred | Broken: shows through sharply. Blur and material layers suspected | As D2 |
| D4 | Disk Utility | Whole window drawn | Broken: only the close and zoom buttons | Whole window right in the running VM of 0.0.14 (dark look). It lists the disks once `diskarbitrationd` and `storagekitd` run, which 0.0.15 starts |
| D5 | Startup Disk, opened from the VM's Terminal | Whole window drawn | Broken: see-through, only the buttons | Whole window right in the running VM of 0.0.14; its list of systems is empty |
| D6 | One window per kind of layer (solid, text, title bar, material, Metal), compared in the guest's own picture and on the Mac | All drawn in both | To write | As before |

## Windows

| # | Test | Expected | 0.0.11 | 0.0.12 to 0.0.14 |
|---|---|---|---|---|
| W1 | A second app opened from Terminal | Gets its own window on the Mac | Works | As before |
| W2 | Cmd+N in Terminal | Second window on the Mac, active in the guest too | Works | As before |
| W3 | Cmd+` | Switches between the app's windows | Works | As before |
| W4 | Cmd+T in Terminal | New tab | Broken: Terminal ends with signal 11 in `CA::Layer::set_sublayers` while AppKit makes the tab bar (0.0.13). `uvm-draw tabs` ends the same way without Terminal, in the light look; `uvm-draw tabs-dark` tries the dark one | Works in 0.0.14: two tabs, no crash. The dark look cured it |
| W5 | Two guest windows that overlap | Each Mac window shows only its own content | Broken: each shows a cut-out of the guest's whole screen | Written for 0.0.16: a covered window keeps a picture of its own, which takes only what shows. Which parts show is tested on Linux (`test/test_cover.c`). The Mac's side ran right on a GitHub Mac against a made-up guest (`test/test_host.m`, 25 December): nothing of the front window or the desktop in the covered one. Not run with a real guest |
| W6 | Zoom button and double-click on the top bar | The window grows and stops at the Dock and the menu bar | Partly: grows, but ignores the Dock | Written for 0.0.16: the Mac tells the guest where its Dock is. In the guest a Dock of 100 points at the bottom cuts the free place for windows from 770 to 670 points, under emulation. Not run on a Mac |
| W7 | Zoom with the Dock left, right, bottom, hidden, and on a second display | As W6 | To write | As before |

## Pointer

| # | Test | Expected | 0.0.11 | 0.0.12 to 0.0.14 |
|---|---|---|---|---|
| P1 | Pointer over the window | Only one pointer | Broken: the Mac's and the guest's both show | Fixed, not run |
| P2 | Pointer in Terminal's first window, right after it opens at the top of the screen | Guest position equals Mac position, within 1 point | Broken: about 10 points too low. The Mac's menu bar pushes the window down and the guest isn't told. Confirmed: moving the window fixes it | Fixed, not run. The arithmetic is tested on Linux (`test/test_place.c`) |
| P3 | Same in a window opened lower (Terminal's second window, Disk Utility) | Within 1 point | Works | Same test on Linux |
| P4 | Same after moving, resizing and zooming | Within 1 point | Works after a move; resizing and zooming to write | Same test on Linux |
| P5 | Pointer changes from arrow to text cursor and back | Right shape and position each time | To write | As before |
| P6 | Pointer leaves the window, the app loses focus, the VM stops, or the picture is still black | The Mac's pointer shows | To write | Outside the window yes, not run; over a black picture not built |

## Keyboard

| # | Test | Expected | 0.0.11 | 0.0.12 to 0.0.14 |
|---|---|---|---|---|
| K1 | Type `whoami` and `uname -a` in Terminal | `root`, and the arm64 VM kernel | Works | As before |
| K2 | Cmd shortcuts reach the guest app (Cmd+C, Cmd+V, Cmd+N, Cmd+W, Cmd+Q) | The app acts on them | Cmd+N and Cmd+T arrive; the others to write | As before |

## Dock, menus and closing

| # | Test | Expected | 0.0.11 | 0.0.12 to 0.0.14 |
|---|---|---|---|---|
| A1 | Dock icon and name | The app's own | Broken: generic `exec` icon, named `uvm-boot-test` | Icon works; the name since 0.0.13 |
| A2 | Dock menu | The app's own: its windows with the front one marked, and its entries (Terminal: New Window, New Window with Profile, New Command…, New Remote Connection…) | Missing | Written for 0.0.16: the app's windows, the front one marked, and those in its Dock. The Mac's side ran right on a GitHub Mac against a made-up guest (`test/test_host.m`, 25 December). Not run with a real guest. The app's own entries, such as New Window, are still missing |
| A3 | Menu bar while the VM app is in front | The app's own menus | Missing | Written for 0.0.16: the app's menus in the Mac's menu bar, read anew each time a menu opens; what is chosen goes to the app. Terminal's real menus were read in the guest under emulation (26 December). Shortcuts are tested on Linux (`test/test_keys.c`). The Mac's side ran right on a GitHub Mac against a made-up guest (`test/test_host.m`, 25 December): marks, shortcuts, disabled entries, submenus, and Hide, which acts on the Mac |
| A4 | Close the last window of an app that quits with it (Disk Utility) | App and VM end, icon goes | Works | As before |
| A5 | Close the last window of an app that stays open (Terminal), then click its Dock icon | A new window opens | Broken: the icon stays and does nothing | Works since 0.0.13, but through Cmd+N, because the guest refused the reopen event with error -600. Cause: Apple's event service (`appleeventsd`) wasn't running. With it the event is answered (running VM). In 0.0.15, not run |
| A6 | Quit from the Dock | App and VM end, icon goes; an app that refuses to quit keeps its window | To write | As before |
| A7 | Close a window | It disappears at once, never black | Broken: black for about a second | Fixed, not run: the last good picture stays for up to 3 s |

## The display

| # | Test | Expected | 0.0.11 | 0.0.12 to 0.0.16 |
|---|---|---|---|---|
| P1 | Leave an app alone for 15 minutes | Its windows still show it | Not tried | Before 0.0.16 the guest's display went to sleep after about 13 minutes without input, seen under emulation. 0.0.16 holds it awake, not run |

## Key store

| # | Test | Expected | 0.0.11 | 0.0.12 to 0.0.14 |
|---|---|---|---|---|
| T1 | Start Calculator, Web Browser and Safari | A window opens | Broken: the app waits for ever on the guest's key store (seen for Calculator on 0.0.11 and for all three on 0.0.10) | With the change in 0.0.16 Web Browser opens its window under emulation (25 December, 23:53 UTC). Safari and Calculator not tried with it, none of the three on a Mac |
| T2 | Open the guest's key store directly, with and without promised storage and `-restore` | An answer within 1 s | Broken: none of the four answers within 8 s | With `STORAGE_WAIT=off` it opens in 15 ms and gives the lock state in 65, under emulation. Not run on a Mac |

## How to run them

- Without a Mac: window positions, pointer mapping and Dock limits as unit tests with made-up screens and frames.
- On a Mac: read the guest's pointer position, window list and own picture from inside, and compare them with what the Mac's window shows. No phone photos needed.
- GitHub's Macs only where the graphics card or the hypervisor is needed, in one session per release.

## Recovery's own apps

In the order they are worked on. "Given" is what the app needed beyond the minimal base and the jobs of the window layer.

| App | Starts | Draws | Usable | Given |
|---|---|---|---|---|
| Terminal | Yes | Yes, from 0.0.14; picture 30 s late, cured in 0.0.15 (not run) | Yes | The dark look, the graphics card in a process of its own, the word to begin that `loginwindow` gives on a Mac, `appleeventsd` for clicks on the Dock icon and Quit |
| Disk Utility | Yes | Yes, in the running VM of 0.0.14 | Lists the disks; nothing else tried | As Terminal, and `diskarbitrationd` and `storagekitd` |
| Startup Disk | Yes, from Terminal | Yes, in the running VM of 0.0.14 | Its list is empty | As Terminal |
| Web Browser | Yes, under emulation with 0.0.16's parts | Its window, 1280 x 770, fills the guest's screen; 96% of the points aren't black. Nobody has looked at it yet | Not tried | As Terminal, and the key store with `STORAGE_WAIT=off`. macOS starts `containermanagerd`, `secinitd`, WebKit's GPU program and `ViewBridgeAuxiliary` for it, all of which recovery has |
| Startup Security Utility | This recovery image has no program for it, only its texts and pictures | | | |
| RepairAssistant | Yes; in the light look it ended with a segmentation fault | Yes, in the running VM of 0.0.14 | Not tried | As Terminal |
| Language Chooser | Runs | No window within 14 s, cause open | No | |
| MenuBarAgent and the other helpers | When an app needs one | | | |

Not from recovery: Safari (from Apple's full system) and Calculator (from the user's Mac). Both waited for the key store and weren't tried since it opens.

## From the tests of 0.0.16 and 0.0.17

On the owner's Mac, 2026-12-26. "Session" means tried in the VM's side only.

| # | Test | Expected | Seen | 0.0.19 |
|---|---|---|---|---|
| A8 | Terminal's own entries in its Dock menu, below the windows | New Window, New Window with Profile and its list, New Command…, New Remote Connection…, each works | 0.0.16: missing | Written. Session: all entries read, New Command… works |
| W8 | Yellow button, Cmd+M, Minimize in the Window menu | The window goes into the Mac's Dock with its picture. A click there, or its name in the Dock menu, brings it back | 0.0.16: gray in every app | Written. Session: away and back within 0.5 s. Terminal's button stays gray, Cmd+M works there |
| W9 | A question of an app: RepairAssistant's Cmd+Q, Terminal's Cmd+W while `sleep 999` runs | Only the question itself shows, on its window, and moves with it. No brighter patch in the window, while it shows and after | 0.0.17: a window of its own, too large, and a brighter patch | Written. Session: the question is no longer a window of its own |
| S5 | Open each app and watch its first second | No black window | 0.0.16: black for 1 to 2 s in Disk Utility and Startup Disk | Since 0.0.17 a window waits for its first picture; not mentioned since |
| N1 | Web Browser: open google.com | The page | 0.0.16: no such name. 0.0.17: "You Are Not Connected to the Internet" | Both causes repaired. Session: macOS says it's online |
| N2 | In the VM: open 192.168.127.254 and an address of the home network | Refused | Not tried; reachable up to 0.0.17 | Refused by the filter, tested on Linux |
| C1 | Calculator | Its window, with letters | 0.0.16, 0.0.17: no window | Window's cause repaired. Its letters will be question marks |
| R1 | RepairAssistant: open its menus | They open | 0.0.16: froze | Works in 0.0.17 |
| U1 | Disk Utility: the disk "uvm" | Mounted at /, both disks with name and icon | 0.0.16: not mounted, second disk without name and icon | Mounted since 0.0.17, not looked at. Names and icons open |
| U2 | Startup Disk's icon in the Dock | Its own | 0.0.16: none | Written, not run |
| F1 | Safari | Its window | 0.0.16: ends with signal 6 | Open |

## From the test of 0.0.19

| # | Test | Expected | Seen | 0.0.20 |
|---|---|---|---|---|
| N1 | Web Browser: open google.com | The page | 0.0.19: the page | Works |
| N3 | Web Browser with a white page open | The bar with the address and the buttons above the page | 0.0.19: no bar, the page fills the window | Written: the light look's files come from this Mac |
| N4 | Web Browser: a new tab, with a white page open | The tab bar with both tabs | 0.0.19: ends with signal 11 while it makes the tab bar | The same repair |
| A8 | Terminal's own entries in its Dock menu | All four, and the profiles | 0.0.19: all there | Works |
| A9 | The app's icon in the Dock, at the start and after a minute | Its own | 0.0.19: a gray placeholder for Terminal | Written: set again after each change |
| W8 | Yellow button, Cmd+M | The window goes into the Mac's Dock | 0.0.19: gray in Terminal and Web Browser, so nothing happens. Both apps decide that themselves in recovery | Open |
| W9 | RepairAssistant's question before it ends, from Quit in its Dock menu | One window, no brighter patch | 0.0.19: right. RepairAssistant has no Quit entry with a shortcut, so Cmd+Q does nothing, as in Apple's recovery | Works |
| S5 | Open each app and watch its first second | At once a window in the Mac's own light or dark color with a spinner, then the app's picture. Never black | Not tried | Mac's side tested on a GitHub Mac |
| S6 | Open an app that ends before it draws | The window with the spinner goes away with the app | Not tried | Written |
| S7 | Close Terminal with the red button, Cmd+W and Cmd+Q | The last picture, and the spinner if it takes longer. Never black | 0.0.19: black for up to a second | Written |
| S8 | An app whose window is really black, without a title bar | It shows black after 5 s | Not tried | Written |
| V1 | Show Whole Screen from the item in the Mac's menu bar, from VM and from the Dock menu, with two app windows open | One window with the guest's whole screen, its menu bar and both windows. The app windows are gone from the Mac | Not tried | In 0.0.21 |
| V2 | The same again | Both app windows at their old places, in the same order | Not tried | In 0.0.21 |
| V3 | In the whole view: green button, then back | macOS's full screen in a Space of its own, then the window again | Not tried | In 0.0.21 |
| V4 | In the whole view: click a button, select text, drag a window, in a small and in a large window | Everything lands where the pointer is. The pointer changes its shape | Not tried | In 0.0.21 |
| V5 | In the whole view: Cmd+Q, Cmd+W, Cmd+Tab | Cmd+Q and Cmd+W go to the app in the VM. Cmd+Tab stays the Mac's | Not tried | In 0.0.21 |
| V6 | Minimize a window in one view, then switch | It stays minimized, and the Dock brings it back | Not tried | In 0.0.21 |
| V7 | The red button of the whole view | Back to the app windows. Nothing in the VM ends | Not tried | In 0.0.21 |
| V8 | Resize the whole view, or open it on a screen of another shape | The guest's screen fills it, sharp. Back in the windows it has its first size again | Not tried | In 0.0.21 |
| P1 | Take a screenshot of a window alone (Cmd+Shift+4, space) with the pointer over it | No pointer in the picture | 0.0.19: the VM's arrow is in it | Session: the VM's pointer is hidden |
| P2 | Move the pointer over a window, then to another Mac app | No pointer stays behind in the window | 0.0.19: it stays | The same repair |
| P3 | Move over Terminal's text, its title bar and its edge | Text cursor, arrow, resize arrows, each pointing where the click lands, in the size the VM uses | Not tried | Session: all three shapes and their hot spots are told. The Mac's side is tested on a GitHub Mac |
| C1 | Calculator | Its window, with letters | 0.0.19: not tried | Letters: written, not run |
| F1 | Safari | Its window with www.apple.com | 0.0.16: ends with signal 6 | Two causes repaired, not run |

## From the test of 0.0.20

On the owner's Mac, 2026-12-26. "Session" means tried in the VM's side only, with a Mac that shows its windows.

| # | Test | Expected | Seen | 0.0.21 |
|---|---|---|---|---|
| N3, N4 | Web Browser: white page, new tab, dark and light | Bar and tab bar | 0.0.20: both there | Works |
| A9 | The app's icon in the Dock | Its own, also with no window open | 0.0.20: right | Works |
| A10 | Cmd+Q in Terminal, eyes on its Dock icon | The icon goes. It never turns white | 0.0.20: white for less than a second before it goes | Written: the entry goes before the program ends |
| A11 | An app that ends by itself with its last window, such as Calculator | Its icon goes. Terminal's stays while it runs without a window | Seen only with an app started by hand in a session, where the icon belongs to the session | Not tried |
| S7 | Close Terminal in every way | Never black | 0.0.20: a fade instead of black | Works. Cause below |
| S9 | Open Calculator the first time after a start, eyes on its first second | The window's empty color, a spinner after a quarter of a second, then the app. Never black | 0.0.20: spinner, black, app | Written: a window counts as drawn once a quarter of it or most of its title bar is, and shows a copy of its picture for its first second |
| S10 | A light window, eyes on its corners | Round, nothing dark outside them | 0.0.20: small dark corners | Written: the radius follows the guest's |
| P1 | A screenshot of an app window with the pointer over it, and one of a window in the background | No pointer in the guest's picture | 0.0.20: the guest's pointer is there | Session: stays hidden while programs start and end |
| P2 | Pointer over text, a link, a window's edge | The Mac's pointer changes its shape | 0.0.20: it didn't | Session: the guest tells every shape. Mac's side changed, not seen |
| G1 | Web Browser: open two pages, then swipe right with two fingers | The page before | 0.0.20: nothing | Written, from macrdp. Not tried with a trackpad |
| C1 | Calculator | Its window, with letters | 0.0.20: ends with the window server | Session: its window, with letters |
| F1 | Safari | Its window | 0.0.20: ends with the window server | Session: three causes in a row, all changed. Its window hasn't been seen |
| F2 | Linux: a disk that lacks a file of the folder it covers | Found out | | Test in every run, and the app compares each disk after making it |

Web Browser in the VM on an M5 Max with macOS 26, one run each, nothing to compare with from the Mac itself: fast.com 380 Mbps, Speedometer 3.1 56.0 ± 5.2, JetStream 3 479.21,
MotionMark 1.3.2 10129.36 at 60 frames a second ± 5.35 %.

## The session for the night, 0.0.22

| # | Test | Expected | Seen |
|---|---|---|---|
| H1 | Start it, look at the window | "Remote session open until" with a time twelve hours ahead, in the title and in red | Not tried |
| H2 | Linux: every word that isn't in the list, more words, paths, too many requests, a VM that keeps ending | Refused; the pauses grow, then it stops | In every run |
| H3 | Kill the VM from inside | It's back after some seconds, through the same tunnel | Not tried |
| H4 | Ask for pictures with other windows of the Mac in front | Only the VM's windows, whole | Not tried |
| H5 | Leave it on power for an hour | The Mac is awake, the display may be off | Not tried |
| H6 | Stop | The tunnel is closed, the VM and `caffeinate` are gone | Not tried |

## From the test of 0.0.21

| # | Test | Expected | Seen | 0.0.23 |
|---|---|---|---|---|
| P1, P2 | The pointer, in screenshots and over text and edges | The Mac's only, in the guest's shapes | 0.0.21: right in both directions | Works |
| G1 | Web Browser: swipe back | The page before | 0.0.21: works | Works |
| A10 | Cmd+Q, eyes on the Dock icon | It goes | 0.0.21: white for a moment again, fine with the owner | Left |
| C1 | Calculator | Its window | 0.0.21: ends with signal 5, "SFSymbols.framework has no CoreGlyphsPrivate bundle", because it was told that this isn't recovery | Session: opens, spinner, then its picture, no black. It isn't told so any more |
| F1 | Safari | Its window | 0.0.21: ends with 1, no container. The containers' keeper started after the same change and ended at once | Session: its window, empty page. Starts without the variable that recovery's programs get |
| F3 | The green button of one window | That window alone in full screen, the guest's window as large, and back | 0.0.21: a glitch for a second, then as before | Written: the Mac has the full screen, the guest's window takes its size |
| V9 | Every protection on (`UVM_VMM_SECURE=1`) | In 0.0.44 Terminal and the browser open in 12.6.1, 13.6, 14.6.1, 15.6.1, 26.6.2 and 27.3.1. In 0.0.43 itself 15.6.1, 26 and 27 do, 12 to 14 stop at launchd |
| V10 | The item in the Mac's menu bar | There with the first window, switches both ways, gone with the VM | | Written |
| A12 | Web Browser started from Terminal | A Dock icon of its own | 0.0.21: a window under Terminal's icon | Design only |
| M1 | Menus, popovers and tooltips of the guest, such as the one of Calculator's button at the top right | Their own shape and round corners, with the Mac's shadow and windows behind them | 0.0.22: a black area around the menu | 0.0.23 the same, in Safari too. Written: the guest sends the shape of what is drawn, arrow and corners included |
| M3 | An open menu of the guest, then a click on another app, Exposé or another Space | It closes in the guest too, and never lies over other apps' windows | 0.0.22: stays on top of everything | Written |
| M4 | Move a window up as far as it goes, in both views, with and without a notch | Up to the Mac's menu bar with no gap. In the whole screen up to its top edge, with the menus in the Mac's menu bar | 0.0.22: an empty strip | Written for both. From 0.0.25 on the strip has the guest's own menu bar, see M8 |
| A13 | Quit the last app of a VM that runs on | After 2 s the VM's own name, icon and small menu. With several apps, those of the one in front | 0.0.22: Calculator's stay | Written |
| M2 | Calculator's button at the top right | Its symbol | 0.0.22: empty | 0.0.23: still empty. Session: recovery's own bundle of the public symbols lacks `calculator.fill`. Written: all of them come from this Mac |

## From the test of 0.0.23

| # | Test | Expected | Seen | Now |
|---|---|---|---|---|
| F4 | Safari: open google.com and apple.com | The pages | 0.0.23: blank, with their titles, and "This webpage was reloaded because a problem occurred" for one. Web Browser shows them | Written. In the session a page with text, canvas, WebGL and a video's controls shows: the VM has no sound, macOS's sound server ended at every start there, and WebKit waited for it |
| M5 | Safari's question about the default browser | A dialog in its own shape, in front of Safari's window and not of other programs | 0.0.23: a square window with a piece of what's behind it, in front of everything | Written: only menus and tooltips lie above all, and the dialog gets its shape |
| M6 | The window behind an open dialog or menu, also in a picture of that window alone | The page as it is | 0.0.23: the part under the dialog shows what was there before the page moved | What the guest's screen can't show stays as it was seen last. It's hidden by the dialog itself, but not in a picture of the window. The square rest around the dialog is gone with M5 |
| M7 | Safari's tab group menu and the share button | A menu, and a popover with its arrow, filled | 0.0.23: black around both, only a spinner in the popover | Shape: written. The spinner: open |
| F3 | The green button in Safari | As before | 0.0.23: a black area as large as the screen with the window in the middle, then as before | Written, see above |
| K1 | Copy text on the Mac, paste in Terminal, Safari and Web Browser, and the other way round. Then styled text and a picture | It arrives, and the Mac may ask once whether "uvm-start" may paste | | Written, both sides tested in the session |
| K2 | Copy a password from a password manager, or switch "Share Clipboard" off in the VM's menu, and paste in the guest | Nothing arrives | | Written, the first tested in the session |
| M8 | The whole screen with Terminal, then Safari and Calculator together; open a menu, click the other app's window, change the window's size, full screen | The guest's own menu bar at the top, with the Apple menu and the front app's menus, over the whole width at every size. The Mac's menu bar has only VM and Window | In the session: the bar shows, a menu opens, and it follows the front app | Written. The new sizes haven't been tried |
| B1 | The yellow button of Terminal and Web Browser | As on any Mac | Gray | Stays, also without the variable that marks recovery, tried with both. Safari and Calculator have it |
| V11 | The whole screen: name, Dock menu and icon | The VM's own name, only "Show App Windows" in the Dock menu, macOS's blank icon | 0.0.23: Safari's name and entries, an icon drawn by us | Written |

## From the test of 0.0.26

The owner's report of 26 December 2026. What 0.0.27 changes is written and not run on his Mac.

| # | What | Should be | Was | Now |
| --- | --- | --- | --- | --- |
| K3 | Arrow keys in Terminal | They move the cursor | Stopped for a while, then worked again. Cause not found. One way it can happen: the guest's menus are also in the Mac's menu bar, and an entry with an arrow key as its shortcut takes the key before the window | 0.0.27: every key goes to the window first |
| K4 | Cmd+` | The program's next window | Nothing, or a window of the Mac's side alone | 0.0.27: the guest raises the window. Test in `test_host.m` |
| W10 | A window picked in Mission Control | It's in front in the guest too | It stayed behind another one there, so clicks went to that one | 0.0.27, also for windows of other programs. Test in `test_host.m` |
| M8 | The VM's own menu bar in the whole screen | A click opens a menu | Shows, but nothing opens | 0.0.27: the entry under the pointer is opened by way of accessibility. Never seen to work |
| F5 | Full screen, then Return to Default Size | The window's real size | The picture was stretched | 0.0.27: real size in the middle, black around |
| F6 | A new tab, or another tab, in full screen and in a normal window | The window stays | Full screen ended, or one window closed and another opened: each tab is a window of its own in the guest | 0.0.27: the Mac's window goes on with the next tab. Test in `test_host.m` |
| F7 | Other windows while one has a full screen | Their own picture | A cut-out of the full screen one. The guest's screen changes its size then, and the copies were made anew from the covered screen | 0.0.27: the old copies stay, at the new size |
| F8 | The app knows that it's in full screen | Its own full screen layout | It only gets a large window | Open: recovery has no Spaces |
| P5 | The pointer over the green button, then elsewhere | It changes | Stays as it was at times | Open |
| D7 | The Dock icon of the whole screen | macOS's own blank one | A drawn one that looks wrong | 0.0.27: none is set |
| D8 | From the start to the first window | A sign that something happens | Nothing | 0.0.27: an icon that bounces |
| D9 | Disk Utility opened from Terminal | An icon, name, menu and windows of its own, and it comes to the front | Its icon with Terminal's name and both programs' windows | 0.0.28: each app with a Dock icon gets a program of its own on the Mac (`window/apps.h`). Test in `test_host.m` |
| D10 | Whole screen with two apps, and back | One icon for the VM, then both again | | 0.0.28, to try |
| D11 | Quit Terminal while Disk Utility from it is open | To decide: today the VM ends with the app that it was opened with | Ends | As before |
| P3 | Rest on the green button until its menu shows, move out of the window and back over text | The menu closes, the pointer changes its shape, the arrow keys reach the text | The pointer kept its shape, and the arrow keys stopped for a while | After 0.0.28: the guest hears that the pointer left. That both faults come from that open menu is a guess |

## From the test of 0.0.27

The owner's report of 26 December 2026, evening. 0.0.28 is the first build with the changes.

| # | What | Should be | Was | Now |
| --- | --- | --- | --- | --- |
| D8 | From the start to the first window | The bounce of an app that starts, from the first moment | An icon only when the VM's program said "started", with the quicker bounce that asks for attention | 0.0.28: macOS starts the first app's program before the VM is prepared, and it says that it has started only with its first window. `test_host.m --apart` reads macOS's own mark for that |
| W11 | Cmd+` between two windows, and Mission Control with windows that lie over each other | Each has its own picture | The front window's body and shadow were in the picture of the one behind it: it was cut out of the shared screen | 0.0.28: the guest's window server draws a covered window by itself, and the changed strips go to the Mac (`window/panes.h`). Seen in the session, whole and clean |
| F6 | A new tab, or another one, in full screen and in a normal window | The window stays, nothing flickers | Full screen ended, and the window flickered. In full screen the next tab's window is a little narrower at first (2022 points of 2057), so the Mac took it for another window | 0.0.28: a window of the same app that covers at least 70 % of the old one's width and height takes its place. Test in `test_host.m` |
| M8 | The VM's own menu bar in the whole screen | A click opens a menu | Nothing. Recovery's apps believe that their menu bar is at an infinite place, so the press that accessibility offers opens nothing, and leaves that menu empty | 0.0.28: a second program in the guest opens the menu at the right place and tells the app what was chosen (`window/bar_menu.h`). Seen in the session: opens, slides to the next menu, an entry acts |
| D7 | The Dock's name while the whole screen shows | "macOS VM" | The app's | 0.0.28: the whole screen has a program of that name. Test in `test_host.m --apart` |

## 0.0.29 to 0.0.33

Speed came before windows in these builds. What changed for windows, and what was looked at in the sessions of 26 and 27 December 2026:

| # | What | Should be | Was | Now |
| --- | --- | --- | --- | --- |
| G1 | What lies behind a window or a pane | Blurred through it | Blurred, with the graphics card in Apple's own process | 0.0.31 to 0.0.35 not, since the card moved into our process, which can keep compiled programs. In the session with 0.0.36's code yes, menus, panes and `backdrop-filter`, at the same speed |
| G2 | WebGL in a web page | A picture | A picture | Web Browser can't have it, recovery lacks the library. Safari: to be tried in 0.0.36 |
| X1 | A program for windows in a session of experiments without them | A line that says so | A crash report of macOS on the owner's screen | 0.0.33: it looks first whether it can reach the window server |
| X2 | The box and the time in the experiments dialog | As they were last | Windows off and one hour each time | 0.0.33: remembered |
| S1 | Terminal, Disk Utility, Startup Disk and Web Browser with all of 0.0.33's changes | Whole windows, menus and text | | Seen in the guest's own picture, 27 December. Web Browser without a page, since the sandbox has no network. Not yet by hand |

## 0.0.40: three apps in twelve versions of macOS

Terminal, Disk Utility and Safari or Web Browser were opened by scripts on an Apple M5 Max in 12.0.1, 12.6.1, 13.0, 13.6, 14.0, 14.6.1, 15.0, 15.6.1, 26.0, 26.6.2, 27.0 and 27.3.1. Each window was drawn whole in the picture taken five seconds later.

| # | Test | Expected | 0.0.40 |
|---|---|---|---|
| V1 | Open each of the three apps in each version from the app's menu | The window comes, whole | Works from scripts, the menu itself not tried |
| V2 | Type in Terminal of each version | The letters show | Not tried before 27 |
| V3 | Move, resize and close a window of an older version | As in 27.3.1 | Not tried |
| V4 | Menus of an older version's app | As in 27.3.1 | Not tried |
| V5 | A web page in Safari of 12 to 15 | It shows | Not tried with a network: the experiments' sandbox has none for the VM |
| V6 | Disk Utility of 12 | The disks are listed | Works, 5 to 8 s after the window |
| V7 | Full Safari and Calculator in 27.3.1 | As before, Safari opens once and not twice | Not tried since the change |

## 0.0.42: more than a picture in the older versions

By scripts on an Apple M5 Max on 27 December 2026, in 26.6.2, 15.6.1, 14.6.1, 13.6 and 12.6.1. The scripts sent the same lines that the app sends for clicks and keys. Nobody has done it by hand.

| # | Test | 0.0.42 |
|---|---|---|
| V2 | Type in Terminal | Works in all five |
| V3 | Move a window | Works in all five (Terminal and Disk Utility). Resizing and closing not tried |
| V4 | An entry of an app's menu | "About" opens in all five. No other entry tried |
| V5 | A web page | The page of the VM's own gateway shows in 26.6.2, 15.6.1 and 12.6.1. On 14.6.1 Safari's page helper ends itself (solved in 0.0.44). On 13.6 Return does nothing in the address field. 13.0 and 14.0 don't take an address either, cause unknown |
| V8 | The letters in Disk Utility of 12.0.1 | Clean. The broken ones were in a badly shrunk picture |
| V9 | Every protection on (`UVM_VMM_SECURE=1`) | 15.6.1, 26 and 27 open. 12.6.1 stops at launchd. 13.6 and 14.6.1 not known: our test disks held 27.3.1's list of trusted programs |
| V7 | Full Safari and Calculator in 27.3.1 | By hand in 0.0.42: Calculator works, Safari ends in its first seconds. 0.0.43: Safari opens in 3 of 3 starts by script, the start page is whole |
| C2 | Calculator's button at the top right | Empty, open |

## 0.0.45, 28 December 2026, by script on the owner's M5 Max (macOS 26.7.2)

Each version's system disk made anew with 0.0.45's own programs, then Terminal twice, Disk Utility and the browser, one start each unless it says so. From the click to the first real picture, ms. Pictures looked at.

| macOS | Terminal, first start | Terminal, second | Disk Utility | Browser | Picture |
|---|---|---|---|---|---|
| 27.3.1 | 3734 | 1087 | 928 | 884 | right |
| 27.0 | 2726 | 1131 | 993 | 931 | right |
| 26.0 | 2770 | 1541 | 827 | 943 | right |
| 15.0 | 1440 | 791 | 666 | 1083 | right; Safari says once "This webpage was reloaded because a problem occurred" |
| 14.0 | 1310 | 799 | 655 | 1053 | right |
| 13.0 | 1196 | 673 | 576 | 806 | right |
| 12.0.1 | 1144 | 734 | 639 | 970 | right, Safari's page stays empty |
| 11.7.11 | | 1090 | 647 | 1566 | right, Safari's page stays empty |
| 11.3 | | 1031 | 625 | 1516 | right |
| 11.0.1 | | 1106 | 689 | 1594 | right |

12.6.1, 13.6, 14.6.1, 15.6.1 and 26.6.2 were last started with 0.0.44. The session has no network for the VM, so Safari shows its own page or none.
