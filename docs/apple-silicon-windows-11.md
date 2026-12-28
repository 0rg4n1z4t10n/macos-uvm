# Windows on macOS 11.0.1 to 11.3.1 without a Metal driver for a VM

27 December 2026. Read from Apple's files of each release (names, matching rules, which function calls which). Nothing here has run on a Mac yet.

All options side by side, with 11.4's pieces, for each release: [graphics-before-11.4.md](apple-silicon/graphics-before-11.4.md) (28 December).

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

## What the Mac said (27 December 2026, evening)

Option 1 stops at the window server. The driver starts, its screen can be opened and its picture mapped by a program with the server's own user, and Terminal is drawn; but on a stand-in screen of 1920 x 1080. The server never looks at an IOFramebuffer.

The reason is in SkyLight. CoreDisplay does hold the search described above, in the half for Apple silicon too, but there `WS::Displays::CAManager()` always makes a `CAWSManager`: Core Animation's own display server, which only knows IOMobileFramebuffer, the interface of iPhone and iPad screens. No setting, argument or file is asked on the way. Where it finds none, it draws on the stand-in.

- **Now: 2 in a smaller form.** A program in the VM takes the pictures that the server offers to every screen recorder (CGDisplayStream) and copies them into the plain screen's memory. Nothing of Apple's is changed. It costs one copy of what changed per frame.
- **5. The A12Z's own screen, imitated.** The kernels of 11.0.1 to 11.2.3 already run on an imitated A12Z, and Apple's driver for its screen (an IOMobileFramebuffer) is in those releases. The server would then hand over finished frames by itself, with a signal for each. qemu-t8030 shows that such a driver can be satisfied for an A13 with iOS 14. It needs the screen controller's registers, its memory translation and its interrupts; how many of them is unknown until the driver has been read. 11.3's VM kernel would need the driver of another chip joined to it. Worth it only if the copy is too slow.

## Safari on 11.0.1 to 11.3.1 (same night, passes on Linux, not on the Mac yet)

- **11.3 and 11.3.1:** WebKit of macOS 11 stops unless the kernel offers the A12Z's switch for runnable memory. Apple's kernels for VMs don't. `vm_answer_switch` (arm64-boot-test/old/place.c) fills in the three values of the shared page and answers
  for the register, with one number per thread in 1 KB of the kernel's memory that nothing uses. Why at all: WebKit has no other way, and WebKit itself stays unchanged.
- **11.0.1, 11.1, 11.2.3:** Safari's first helper waits for the service class `AppleKeyStore` for ever. `AppleVPKeyStore` exists only from 11.3.1 on. `AppleKeyStore.kext` of the older releases registers its service first and looks for a security chip
  afterwards, so it and the seven drivers it needs join the kernel (arm64-boot-test/old/fetch/drivers-keys-11.0.txt). Nothing of Apple's changes.
