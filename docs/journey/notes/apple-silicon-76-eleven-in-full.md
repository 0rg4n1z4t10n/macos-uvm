# All of macOS 11.7.11 on the A12Z's machine (29 December 2026)

11.7.11 only comes as an update, so its system volume was put together from Apple's pieces and sealed by Apple's own tool. Then it had to start on the machine that we imitate for macOS 11, a 2020 developer Mac with an A12Z.

**The seal.** The total of our volume isn't Apple's, though every file's sum, size, owner, mode, flag, attribute and number is. The same way of sealing gives exactly Apple's total for 11.3, whose untouched volume Apple publishes. So the tool is used rightly and something in 11.7.11's volume differs that none of Apple's four lists names. Not found. The kernel compares the volume with a total that the firmware hands over, so we hand over our volume's own total, and the kernel still checks every block against it.

**Seven things stood between that and a login**, found one after the other by the VM's last words:

1. *The total never arrived.* The old machine builds its device tree in a function of its own, and that one didn't know the settings of a complete system. One function does it for both machines now.
2. *A helper disk from the future.* The small disk with the key store's volumes was a copy of 27.3.1's. 11.7.11 can't read what a newer APFS has written ("Container corruption"). It gets its own, made by its own recovery.
3. *No built-in disk.* The first step of process 1 looks for those volumes on the Mac's built-in disk, and knows it by a mark (`EmbeddedDeviceTypeRoot`) that the driver for plain VirtIO disks doesn't set. A second entry for that driver in the kernel's list, for that one slot and with the mark, is enough.
4. *The start disk's name.* We told the kernel to look for the volume. Then `/` is `...@/dev/disk3s1`, and Apple's tool stops because it can't look that name up. With `boot-uuid`, as Apple's boot program does it, `/` is `/dev/disk3s1s1`, the snapshot's own device. **For 12 and later worth trying too:** it's closer to a Mac and may make other changes unnecessary.
5. *1970.* The machine has no clock chip. The kernel's question for the time reads a register of ours now that holds the Mac's time. Before, the key store's service crashed once per start.
6. *42 seconds.* The checker of Apple's tickets waits that long for the chip's own cipher and then stops the kernel. It left out, together with
7. *the password.* Setting one needs a small store, whose key is made with the same cipher, and waits without a limit. `spindump` in the VM named the function: started before the hang, it still writes its report, while `sample` hangs with everything else that asks for a user.

Neither driver needs the cipher in a VM: each uses it to make a secret of its own unreadable outside the chip.

**What didn't work:** clearing a flag or changing the links' mode before sealing (Apple's lists say otherwise), publishing "IONVRAM" from the kernel at the driver's start (too early, crash), Apple's boot argument for the 42 s (counts only in Apple's own builds), tagging the snapshot as the one to start (accepted, changes nothing in the name), a branch that landed in the middle of a signed call (the M5 stops there at once, an A12Z wouldn't).
