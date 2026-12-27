# macOS 11.0.1 on a kernel made for a tablet's chip

27 December 2026. macOS 11.0.1 to 11.2.3 have no kernel for a virtual Mac. We wanted no part from another release, so we took the kernel that the same system disk holds for Apple's Transition Kit, a Mac mini with an iPad's chip (A12Z),
and joined it with drivers from the same disk. A small monitor of ours plays the few devices of that chip which the kernel asks for. Each step was read on Linux and then tried on an M5 Max.

- **The first words came at once, 1.3 ms after the start.** All 95 private registers of the A12Z that this kernel touches end up in our monitor, which keeps what is written and gives it back.
- **Each stop had one small reason, and none needed a change to the kernel.** A driver made only for Intel left an empty record. A clock rate for USB was missing from the device tree. A list of 72 bytes had 0. The interrupt controller's driver gave up
  without a word because one number was missing. For each we read, by name, what Apple's driver asks for, and gave it that.
- **The driver that fails in silence costs the most time.** The panics each took one try. The interrupt controller took three.
- **One change in memory:** the kernel waits up to 30 s for a clock chip that a VM hasn't got. We set the wait to zero.
- **The disk already held drivers for a VM.** Apple's virtio drivers for disk, network and command channel are in 11.0.1, built for Apple silicon, two releases before Apple's first kernel for a VM. They only speak PCI, so the monitor also plays the A12Z's PCI port.
- **A second processor starts through a pin.** Apple's driver calls a function that the device tree names. On the real chip that is the power manager, a large device. We name the chip's pins instead, a small one: pin 1 goes high, processor 1 starts.
- **The same way carries further than planned.** The A12Z's kernel is still on the disks of 11.4 to 11.6, which have no kernel for a VM either. All of them join with their own drivers. So does 11.7.11, the last one, which comes only as an update of 11.5 GB: its archives are packed in pieces that can be read alone, and 61 MB of them are enough.
- A dead end: a list of clock rates, first with the wrong length, then with values the driver doesn't know. Leaving it out was right.

At the time of writing, the processor, interrupt controller, serial port and 158 of Apple's drivers run on a Mac. The recovery disk, PCI, more processors and the other releases have been checked on Linux only.

Read for this, nothing copied: Apple's XNU source 7195.50.7.100.1; Asahi Linux's documents and drivers for the interrupt controller, PCI port and pins; m1n1; Zhuowei Zhang's start of an A12Z kernel in QEMU.

# Two other finds of the same day

- **A protected start disk that wasn't one.** With every check on, macOS 12 to 14 refused programs, because process 1 has to tell the kernel that "/" is protected before anything else runs. Our first program now does so, with Apple's own call.
- **Safari on 14.6.1 lost its page helper,** because a folder that the system expects to be a disk of its own, Preboot, was a plain folder in our VM. An empty disk in memory at that place was enough.
- Still open: in macOS 13 the Return key does nothing in Safari's address field. A library that recovery lacks is part of the reason, and it may be Apple's own fault.
