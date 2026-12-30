# The second kind of program

2026-12-29, Apple silicon, macOS 27.3.1 in full and Recovery

Three days earlier Rosetta had failed in Recovery: at the first step of an Intel program the VM restarted. We had files of the Mac's own macOS in it, a different release, and thought of a dozen causes.

This time everything came from 27.3.1: a package of 248 KB that Apple keeps for each build. The VM restarted again, but by now we keep a kernel's last words. They named one instruction, a write to a register that no
document of ours explains. A small script printed what stands around it: a check whether the thread is an Intel program, four bits of a control register, then two registers of Apple's own. Apple's hypervisor has those
only for Apple's own virtual machines. The kernel can't know, and ends.

Ten instructions replaced, and Apple's Intel loader ran and asked for its libraries. They weren't there: since macOS 27 they are a part of their own in the release's image, 6.5 GB, attached as one more disk.
Then `/bin/echo` for Intel said its word.

We checked more than a word. The memory order was right, floating point too, and five of the six flags. AF was always 0. Rosetta takes that one from the processor, and the processor doesn't tell us.
Nobody would have noticed from an app that opens.

The surprise came from the speed table: numbers as fast as on the Mac, but a system call 20 times slower. The kernel changes the memory's order at each step in and out, and in a VM each change goes through the hypervisor.
Now it changes only when a processor goes over to a program of the other kind. A call went from 3.5 us to 0.14, below the Mac's own 0.18, and a program starts in 4.2 ms instead of 9.5.

Recovery had failed for the same reason, instruction for instruction, and works with the same cure.
