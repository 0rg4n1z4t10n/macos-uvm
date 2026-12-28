# macOS 26 wants a ticket, 27 doesn't

28 December 2026. All of macOS 27 started from a disk that we built, so 26.6.2 should have been the same work again. Sealing its system volume was: made in our VM with 27's tools, it has exactly the hash that Apple signs. The kernel mounts it. Then nothing: launchd's own loader found no system libraries.

In both releases these come in an image of their own, beside the system. In 27 the loader also takes them as plain files. In 26 a part of launchd looks for the machine's ticket first, the signature that Apple's installer asks for when it puts macOS on a Mac. Without it, it looks nowhere else.

**What we tried instead.** Two boot arguments skip the ticket, but then only the system volume is searched. So we put a link there that leads to the libraries. That changes one entry, and the kernel stopped at once: "volume seal is broken". The seal does what it's for.

So the honest way is the one that a Mac goes: ask Apple's signing service. A request names the version, the VM's kind of board and chip and a number that we make up, nothing of the Mac that it runs on. Apple signs current releases only, so such a ticket belongs with the disk it was asked for.
