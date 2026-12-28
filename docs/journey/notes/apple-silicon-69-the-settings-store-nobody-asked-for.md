# The settings store nobody asked for

2026-12-28, Apple silicon, macOS 13.6

14, 15, 26 and 27 had all come up the same way, so 13.6 looked like a formality. It started, waited ten seconds and gave up on its own libraries.

The part that checks Apple's tickets, AppleImage4, wasn't there. It does one more thing in 13 than in later versions: it writes a random number into the machine's settings, and for that it waits until some settings store reports for duty. Our VM hands over the settings as a finished block and has no such store. From 14 on nobody waits for it, so we had never noticed.

We skipped that step first, by one word in the kernel's memory. 13.6 came up and showed its login window, and nobody could log in: the test user had no password. Setting one stores a key through the boot policy, and that waits for the same store. So two words now make AppleImage4 say itself that the store is there. Both waits end.

One more thing was new. 13 compares the ticket for its libraries with a hash that a Mac's own boot policy holds (`spih`). We put that hash into the device tree, and Apple's check passes.

Desktop after 5.3 s, median of five starts.

What we took from it: skipping a step hides who else waits for its result. The honest answer is a small settings store in the VM, and that is on the list.
