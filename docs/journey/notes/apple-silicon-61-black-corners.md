# Black corners on every window of Big Sur

28 December 2026. With the virtual graphics card every window of macOS 11.0.1 to 11.7.11 had four small black squares where its corners should be round. macOS 12 and later draw them right with the same card. 11.4's borrowed drivers were not the cause, since 11.7.11 with all its own files has the same squares.

**How it was found.** Our VM program wrote down each drawing order that the card passed on to the Mac's Metal: which program, which pictures, how many triangles. One order fitted the corners, a program that mixes the window's color, the background saved before and a mask of 23 x 23 points. Its first picture was the very picture that was being drawn into.

Intel Macs' graphics chips allow that, with a barrier in between. Apple's chips draw in small tiles in their own memory and only write them out at the end, so a program that reads the picture meanwhile finds nothing, here black. macOS 12 uses the same program but reads the point under it directly from the tile. It asks the card whether it may (`isFramebufferReadSupported`), and in macOS 12 the virtual card says yes. In Big Sur it says no.

With that one answer turned to yes in the window server, the corners of 11.3 and 11.0.1 are round. So far that is a small library loaded into the window server of a test VM; a cure inside the card's own bundle would be cleaner.
