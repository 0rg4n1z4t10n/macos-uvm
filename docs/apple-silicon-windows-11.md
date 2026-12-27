# Windows on macOS 11.0.1 to 11.3.1 without a Metal driver for a VM

27 December 2026. Read from Apple's files of each release (names, matching rules, which function calls which). Nothing here has run on a Mac yet.

## What the releases hold

- No Metal driver for an arm64 VM until 11.4 (AppleParavirtGPUMetalIOGPUFamily.bundle). The older AppleParavirtGPU.kext needs IOAcceleratorFamily2, which exists for Intel only.
- **AppleVirtualGraphics.kext, for arm64e too** (seen in 11.0.1, 11.1, 11.2.3, 11.3.1 and 11.7): Apple's driver for two plain VM screens, one of them QEMU's `bochs-display` (PCI 1234:1111, subsystem 1af4:1100). BAR 0 is the picture, BAR 2 holds the screen's description (EDID, any size) and a dozen 16-bit registers. It is an ordinary IOFramebuffer.
- CoreDisplay looks for IOFramebuffer services, and goes on when no Metal device can be made for one ("Failed to create MetalDevice.", an info line).
- SkyLight makes its compositor without Metal (`CompositorSW`) at every start and gives it to every screen that has no accelerator (`_WSGetCompositorForAccelerator`, the same in 11.0.1 and 11.3.1), and Core Animation makes its software renderer when it's asked for one. That is how macOS 11 draws in Intel VMs without a graphics chip.

## Options

1. **Apple's plain screen driver and our Bochs display (chosen first).** About 150 lines in the VMM, a PCI device like the others; the driver joins the kernel from the release's own files, as the PCI drivers do. Nothing of Apple's is changed. The picture lies in memory that the Mac shares with the VM, so showing it costs no exits. Costs: drawing on the processors, no Metal and OpenGL only in software in the VM, no signal for "a frame is ready" (we look at the memory at each refresh of the Mac's screen, or watch which pages were written). Apps that insist on Metal won't work.
2. **WindowServer's own virtual display** (`-virtualonly`, CGVirtualDisplay). No driver at all, but the picture must be copied out by a program in the VM, and the login window's session has to run with other arguments. Second choice, if 1's driver fails.
3. **Our own Metal driver** (a bundle with MTLDevice and so on, sending work to the Mac's Metal). Fast graphics and Metal apps. Months of work, one interface per release, and a library of ours inside the window server and every app. Only if 1 is too slow for what people do with these releases.
4. A driver from 11.4 or later under 11.0's system: out, one release per VM.

## Next

The device as a patch, tested on Linux against the driver's own accesses, then 11.3.1 or 11.0.1 on the Mac: the driver starts, the window server stays up, a first picture. 11.4 and later keep Apple's Metal way. The same screen would also be a fallback for any release where the graphics part doesn't load.

Sources, read and not copied: QEMU's docs/specs/standard-vga; VESA's E-EDID 1.4; the rest from Apple's own files.
