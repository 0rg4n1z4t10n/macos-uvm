# A window that was drawn elsewhere

27 December 2026, on the owner's M5 Max.

11.0.1 to 11.3 have no driver for a VM's graphics card, so they got a plain screen: a piece of memory that the processors draw into. macOS found it, started its driver, and left it black.

The window server was busy all the same. On Apple silicon it draws only through one kind of display, that of Apple's own chips. Finding none, it makes up a display of 1920 by 1080 and draws everything there, for nobody.

So a small helper of ours in the VM asks macOS for that picture and puts it on the plain screen. Three surprises:

- The stream that should deliver the picture says truthfully which parts changed, and delivers black. A still picture of the same part is right.
- The plain screen's memory is a device's, and a copy that starts at an odd place ends the helper. Everything is copied in steps of 16 points now.
- Opening the screen's memory stopped the kernel. It switches its own text off then, and notes that in a place that it had made read-only itself. Those two notes are left out.

Terminal's window came after 1.3 s on 11.3 and 2.3 s on 11.0.1. It's a stopgap: a copy costs time that a real display wouldn't.
