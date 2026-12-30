# One number for a display

*30 December 2026, after macOS Boot Test 0.0.65*

macOS 11's Recovery has the kernel's half of a driver for our graphics card, but not the half that programs load. So its window server draws with the processor, one pixel for each point. Pedro asked for the missing half out of the full system of the same release. In 11.7.11 that works: the card draws. But every window was half its size, because the window server took the screen for one with 3024 real points.

12.7.6 on the same card doesn't. We compared what the two drivers publish. The newer one tells the panel's size in millimetres, the older one tells nothing, and nothing from outside could tell it: not the settings, not a file for the display, not a property set by hand. An evening went into those.

Then a question to the driver itself, through Apple's own library: how fine is this display? The answer was not "I can't tell" but "not found". So it had looked for something. It looks in the device tree, and we write the device tree. With `dot-pitch` in the card's node the window server made two pixels for each point by itself.

Scrolling a Terminal for four seconds costs the window server 0.10 s of a processor now, against 0.40 s without the card, although there are at least four times as many pixels. The start takes 0.06 s longer.
