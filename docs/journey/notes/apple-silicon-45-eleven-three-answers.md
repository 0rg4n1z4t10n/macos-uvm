# macOS 11.3 answers

27 December 2026, on the owner's M5 Max, in a session of an hour.

The kernel for VMs that Apple put into macOS 11.3 printed its first line at the first try, at 16:43. Then it took five faults in ten minutes, each with one cause:

1. The kernel's words: no list of the processors for the interrupt controller. Added.
2. No room for compressed memory: it wanted sixteen times the memory in an iPhone's range of addresses. One boot argument.
3. Apple's launchd ran. With our own first program in its place the program was up, but no command came through. The log of our PCI devices showed the guest asking and us answering, and then silence: the interrupt went to line 65, where macOS 12 listens. The interrupt controller's own state showed that 11.3 had switched on line 33.
4. Two and more processors: one place for each one's half of the controller.
5. The same change for all versions stopped 12.6.1. So a device tree now has to ask for it.

After that 38 of 38 starts answered, in about 0.12 s, with 1 to 8 processors. That's the time of the newer versions, without a single setting of its own for speed.

What helped most was printing the state of the interrupt controller for the old and the new version side by side. A guess about drivers would have taken longer.
