# More than a picture

27 December 2026, on Pedro's M5 Max.

Last night's table said that three apps open in twelve versions of macOS. A picture is not much of a test, so today the older versions had to do something.

**Typing, a menu, a moved window.** Our script sent the VM the same lines that the Mac's side sends when somebody uses the window. On 26.6.2, 15.6.1, 14.6.1, 13.6 and 12.6.1 Terminal took "echo hi" and answered, "About Terminal" opened from the menu, and the windows went where the mouse dragged them.

**The network without a network.** The experiments may not leave the Mac, so no real page can load. But the VM's own gateway has a name and a small web server that answers "404 page not found". Seeing that in Safari on macOS 12 means that the address, the name lookup, the connection and the page all work.

**Two faults that no picture had shown.** On 14.6.1 Safari's page helper crashed forty times a second. macOS's crash reports need services that we don't start, so our own tool learned to listen for every crash in the VM. The first line of the first report told it all: CarbonCore gives up because the helper's sandbox keeps it from a service.
We took one permission after the other away from a small program of ours until it crashed the same way, and that named the service. Only 14.6.1 gives up there. Why Apple's own recovery doesn't crash like this we don't know yet. On 13.6 Return does nothing in Safari, since a menu entry wants a framework that this recovery doesn't hold.

**A drawing fault that was none.** Disk Utility on 12.0.1 had broken letters in last night's sheet. That one picture had come from another tool, which had shrunk it by leaving pixels out. In full size it's clean.

**Every check on.** Another part of the work read Apple's Sandbox on Linux and found why 12 to 15 hung with the base disk in memory: one word that our loader left out in this one case. With it all four versions open again. macOS 15 now starts with every protection on. In 14 and 12 launchd still takes macOS's own services for foreign ones.
For 13 we had put the wrong list of trusted programs into our own test folder and nearly blamed macOS for it.

**Later the same day:** the disk of 14.6.1 had that wrong list too. A command of ours names the version with one setting, and we had used another, so it quietly fetched the list of 27.3.1. It did the same again when we wanted to repair it, and only a comparison of all twelve lists showed it. So what is said above about 14 wasn't proven, only 12. With the right lists 13.6 and 14.6.1 stopped too, so it was true all the same. The way out is in note 43.
