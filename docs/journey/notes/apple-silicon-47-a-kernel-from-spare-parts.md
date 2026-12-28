# A kernel from spare parts

27 December 2026, on the owner's M5 Max.

Apple sells no way to run macOS 11 in a VM on Apple silicon, and its images say so: only 11.3 has a kernel for one. The others have kernels for real Macs, the oldest of them for the developers' Mac with an A12Z.

That one turned out to be the friendly one. It asks for no protected level that a guest can't have, and the same release's disk holds Apple's drivers for a VM's disk, network and command channel. So nothing is mixed: a program of ours joins one release's kernel with its own drivers, and gives them a machine that looks like the A12Z's where the kernel looks.

11.0.1, 11.1, 11.2.3, 11.6 and 11.7.11 answer their first command after about 140 ms with one processor, 10 starts each. 11.3, with Apple's own kernel for VMs, does it in 110 to 120.

What had to be found on the way, each of them a stop with no message:

- The clock is read 8 bytes at once, and ours answered only 4.
- In 11.3, an interrupt of a PCI card arrives on a line that depends on the card's place, not on what the card says.
- 11.7.11's image holds two recovery systems, and the first one we took was Intel's.
- The time was 1970. That kernel knows only the clock chips of real Macs, so the start line tells it the time.
