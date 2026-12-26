# The menu bar that was never ordered in (26 December 2026)

When the guest's whole screen shows in one window of the Mac, it should have a menu bar as any Mac has. Recovery draws it with a program of its own, `MenuBarAgent`. Getting it on the screen took
three steps, and the last one took a night.

1. **It ends at once when it's started by hand.** It wants its Mach services from launchd. With a job of its own it runs, and programs that start afterwards connect to it. A program asks only once,
   when it starts, so the job has to be there first.
2. **It draws, and nothing shows.** Its log says that the bar is always visible, with the right program in front. Its window has the right size, level and place, and full opacity. It just never
   was put in order among the others, and is in no space.
3. **It asks for its window to come to the front, and AppKit leaves that out.** A small library inside the program wrote down each call. `orderFront:` came. In AppKit the way goes on to
   `-[NSWindow _shouldReallyOrderWindow]`, which says no for a window with bit 20 in its style. That bit is on this window alone. It means that the window server puts the window on the screen, and
   in the virtual machine the window server never does.

So the library is all that was needed: a few lines in `guest/bar.c` that make this one method say yes, in this one program. The bar shows with the Apple menu and the front program's menus. They open,
and the bar changes when another program comes to the front. Tried with Terminal, Web Browser, Safari and Calculator.

Why the window server doesn't do its part is still open.

**What the library needed.** Apple's own programs are arm64e and load only arm64e libraries, which our compiler on Linux can't make. An arm64 library that says it's arm64e loads, if it signs each
function that it hands out. That takes one instruction (`paciza`) and four bytes in the file's head.

**Dead ends**, each of them plausible at the time:

- The window server logs "ignoring menu bars from app" for each program. That's how it should be: once the agent is there, programs no longer draw bars of their own.
- "Unknown Display ID" in the agent's log comes before it has read the list of displays, and doesn't matter.
- The session says that nobody has logged in (`kCGSessionLoginDoneKey` is 0). Setting it needs an entitlement and, going by the cause, wouldn't have helped.
- The window server thinks that it runs on an installer disk (it looks for `/etc/rc.cdrom` and `/var/db/.AppleSetupDone`). With both changed it shows no window of any program.
- Overriding the bar's visibility, one space for each display, and ordering the window from another program (refused: it isn't the owner, and an entitlement would be needed).

What it costs: 25 MB of memory and 0.1 s of processor time. Terminal's first window came after 0.5 to 0.9 s with and without it, so the difference is smaller than what our clock can tell.
