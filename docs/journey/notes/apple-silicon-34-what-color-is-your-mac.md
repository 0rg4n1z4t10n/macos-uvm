# What color is your Mac?

27 December 2026

In macOS 12 each app took six seconds to open, whatever we did. The rest of the start was as fast as anywhere. Five of the six seconds were always the same, to the millisecond, and that is how a time limit looks.

The app stood in AppKit, in a function that asks which accent color goes with the color of the Mac's case. A colorful iMac has an answer. AppKit asks a library, the library asks a driver for the part in which the factory wrote down the color, and
in a VM this driver never comes. So it waits five seconds, gives up, and the app takes the usual blue.

**The dead ends:** we thought one of the services that we leave out would have answered, and looked for it. No service does. Then we entered a color in the device tree, in three forms, and nobody read it: the library looks there only after the driver.
What it reads first is another entry, `device-colors`, which says whether there is more than one color at all. Our tree didn't have it. With a 0 there it never asks for the driver.

| Terminal in macOS 12.6.1 | from the click to the first real picture |
|---|---|
| before | 5642 to 6480 ms |
| with `device-colors` | 633 to 780 ms |

**All twelve:** at 08:36 UTC Terminal, Disk Utility and the browser had opened in every recovery system from 12.0.1 to 27.3.1, the oldest and the newest of each major version. The last to give in was 27.0. We had written that 27 doesn't need the display's own
memory, after looking at 27.3.1 alone. 27.0 hung on it like the older ones. Now each version gets that memory, and nobody has to remember which one asks.

**Disk Utility of macOS 12** opened without disks. Its helper hands the work to an older one, `diskmanagementd`, and our short list had left that out.

What the list of fixes has in common: a missing memory region, a missing entry, two missing services, a missing variable, a pause that was too long. All were ours, and none is about a single app.
