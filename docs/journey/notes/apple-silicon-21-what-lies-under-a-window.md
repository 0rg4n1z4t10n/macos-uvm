# What lies under a window

**Seen.** With two overlapping windows, Mission Control on the Mac showed the front window's body and shadow inside the picture of the one behind it.

**Why.** The Mac's windows were cut out of the VM's one shared screen. What another window covers isn't on that screen, and neither is the part under its shadow, which reaches about 50 points further.

**Tried and dropped.** Switching the shadows off in the VM: the window server no longer has the setting for all windows, and lets a program change only its own.

**Works.** The VM's window server draws any single window by itself when asked, covered or not: 25 ms for 4044 x 2420 pixels, without shadow. A program in the VM asks for each covered window, compares strips of
it with the last time, and sends the new ones packed (about 270 KB for the first picture of a terminal, nothing while it stands still). A still window is asked less and less often, at most every 2 s.

**The same evening, tabs.** Each tab is a window of its own. The VM swaps them in one step, but in full screen the next tab's window starts out 35 points narrower. The Mac's side compared places to within 2 points,
took it for another window, closed one and opened the other. That was the flicker, and why full screen ended.

**And the bounce.** The icon that bounced was the one that asks for attention. The slower one belongs to macOS: it lasts from the launch of a program until that program says that it has started. So macOS now launches
a small program for each app, the first one before the VM, and it says so only once its window is there.
