# Three machines in one table (27 December 2026)

Pedro asked how VirtualMac1,1 differs from VirtualMac2,1, whether it has to do with iOS, and what vresearch1 is.

**The certificate.** We laid the boot ROMs of both VMs from macOS 12.0 beta 2 side by side. Of 4,020 different words nearly all were text that had moved by 64 bytes, or lay in one block of data. Two real differences stayed. The first VM gives its chip number as the M1's, and it trusts the certificate that Apple uses for real devices. The second has a number and a certificate of its own. Three weeks after its first beta, Apple had stopped its VM from posing as an M1.

**The table.** Apple's helper program holds three rows: VirtualMac1,1, VirtualMac2,1, and vresearch101 with the mark "restricted". The first row is still there in 27.3.1, though its boot ROM has been gone since 2021.

**iOS.** No image for an iPhone, iPad, Apple TV or Vision Pro names a VM, and none of their kernels has a VM's drivers. But each year since iOS 15 the kernel file names a few more parts of a VM.

**Dead ends.** Our first search through iOS kernels ran for half an hour on patterns without a limit; with one it took two minutes. Apple's published source for its cloud system would have answered some of this at once, but its licence allows a download only on an Apple computer and only to check that system. We downloaded it before reading that, deleted it, and use nothing of it.
