# The look, the pointer and the last black frame

2026-12-26, boot tests 0.0.19 and 0.0.20, on a real Mac and in its remote session.

**Two pointers.** The guest's window server draws its pointer into the picture, so it was in every screenshot and stayed behind in windows that weren't in use. The virtual graphics
card has a way to hand over the pointer, but macOS in the VM never used it. So a program in the guest hides the pointer and reads its look whenever a counter of the window server
changes. Our first try saw one shape and no change, whatever we pointed at. The app wasn't active: we had started it in the background, and only an active app sets the pointer.
After a click the arrow (28 x 40), the text cursor (9 x 18) and the resize arrows (24 x 18) came, each with its hot spot.

**Black for a second at closing.** The Mac already ignored a black picture and kept the last good one, and Terminal still turned black. The graphics card draws into a few pictures in
turn. The one we kept was overwritten a moment later with the next black one. The window now shows a copy of its own, and a spinner lies behind every picture.

**No toolbar over google.com.** The page loaded, the address bar was gone, and a new tab crashed the app. We had seen that crash before in Terminal, and had cured it by giving the VM the dark
look, because recovery has no pictures for the light one (`Aqua.car`). Web Browser turns to the light look over a white page by itself. The files now come from the Mac's own macOS.

**A start that isn't recovery.** Terminal's yellow button stayed gray. Terminal asks macOS whether it runs in recovery, and macOS looks for a folder. Without the folder the kernel stopped after
a minute, four times of four. Apple's published source of the function shows why: launchd is the first to ask, and then does the work of a full start, beginning with a check of the
disk. It stores the answer once in the kernel, where all others read it. So the answer can be changed after launchd has read it.

**The Dock's placeholder.** Terminal's icon was gone from the Dock although it arrived whole from the VM. Our program sets the icon and then its name in the Dock. We think the second made the
Dock forget the first. Not proven when this was written.
