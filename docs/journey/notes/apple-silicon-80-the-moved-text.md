# The text that moved

2026-12-29, Apple silicon, macOS 27.3.1 in full, menu bar and side bars

The pictures of the app tests were nearly all right. In Finder's, the side bar was noise. The first thought was our newest change to the graphics memory. But a start without it had noise in the menu bar too, and so did 13 of 14 starts once we opened Finder and Siri twice before the picture.

Ruled out one after the other: the number of processors, our own 60 pictures a second, the surfaces that programs share (1,155 made, all let go in good order), textures with a copy on the Mac. What was left were small textures made straight out of a program's memory. The log of one start showed 64 such buffers let go and made again, 6 of them at another place. Their textures had the sizes of the broken menu bar items.

Apple's framework makes the buffer anew and forgets the texture on top of it. Now we make that anew too. No start since has shown noise.

Whether Apple's own virtual machines have the same fault we don't know. They run the card in a process of its own.
