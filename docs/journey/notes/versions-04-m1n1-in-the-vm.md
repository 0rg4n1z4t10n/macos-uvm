# m1n1 inside the VM (29 December 2026)

Pedro asked for m1n1, Asahi Linux' boot loader, inside our VM. It's written for real Macs, so we expected to need a changed m1n1. We didn't.

- **What it lacked was a voice.** m1n1 speaks through Samsung's serial port, our VM has Arm's. The three registers it uses are free in ours, so one device now answers as both.
- **Its first stop was a name.** Our device tree calls the boot loader "uvm-boot-test". m1n1 reads Apple's version there to know where the memory's size is written, found none, mapped no memory and
  fell over the moment it switched its tables on. It now gets a tree of its own with a version of Apple's.
- **Its second stop was the emulator.** The same fault came again with right tables. Four instructions of our own showed that Unicorn 2.1.4 follows no page table at all in its default secure setting. One register set, and m1n1 ran through.
- **The second computer isn't needed.** On real Macs a computer at the other end of a cable tells m1n1 what to do. In the VM that end is our monitor: one message of 64 bytes, "start the kernel there".
- **It costs about 0.05 s and saves nothing:** the monitor still brings the kernel. Its worth would be looking into the kernel from outside.

- **On the Mac it worked at the first try:** 27.3.1's Recovery answered its first command after m1n1, eight of eight starts in two rounds, and all of macOS up to a window of Calculator. The kernel was running 0.2 ms after our order.
- **A second went to a port that isn't there.** m1n1 2 sees that integrity protection is off, takes that for a developer's Mac, switches its USB port to a console and waits. Its copy of the tree now says otherwise.
- **As a hypervisor in the VM it doesn't run.** Apple's framework gives a VM the hypervisor's level only in Arm's older form; the switch to the newer one, which m1n1 is written for, can be written and stays off. A dead end
  without changing m1n1, so we left it.

Sources: m1n1 (MIT up to 1.9.9, GPL 2 or later from 2.0.0, read, built unchanged, not copied), Asahi Linux' manual and progress
reports, Unicorn. Details: `docs/apple-silicon/m1n1.md`.
