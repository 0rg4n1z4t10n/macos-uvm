# What the firmware says before the kernel starts

2026-12-28, Apple silicon, macOS 26.6.2 and 27.3.1

Until today we jumped over one check of the kernel: that the system volume is the one Apple signed. The kernel said "could not authenticate personalized root hash", and we took that for a missing ticket. With a ticket at hand we gave it one, signed for this very VM. It refused that too.

Its messages told the rest. First it didn't find our entry, because it looks under `/chosen/secure-boot-hashes`. Then "root_hash size mismatch, expected 4556 but got 32", so it doesn't want a ticket at all. A single hash of 32 bytes failed as well, all three that lie in Apple's file. Reading which sizes the function compares settled it: 208, the whole file as Apple packs it.

On a Mac the firmware has checked the signature by then, and the kernel only wants to know what came out. So the honest start is one line in the device tree, and the jump is gone. The kernel now reads the seal of the volume by itself, for 26 and 27. With a wrong hash it stops, which we saw four times on the way.
