# Direct boot notes: what Apple's kernel needed from our loader

Our own runs, 2026-12-24. Kernel: macOS 27.3.1 (26C91), `RELEASE_ARM64_VMAPPLE`, xnu-13432.61.2, from Apple's restore image.
Machine: QEMU's `virt` in emulation on a hosted Apple silicon Mac, one CPU, 4 GB. Emulated times say nothing about real ones.
Code: [`arm64-boot-test/`](../../arm64-boot-test/README.md).

| Point reached | What stopped it | What fixed it |
|---|---|---|
| Version banner, memory set up, "iBoot version" | An endless loop: the boot progress bar is placed by the screen's height, which is 0 without a screen | Boot argument `-noprogress` |
| Platform driver | Panic "NVRAM size is 0 bytes" | An empty settings store in `/chosen`: `nvram-proxy-data` (V3 format, 64 KB), `nvram-bank-size`, `nvram-bank-count`, `nvram-current-bank` |

Confirmed on the way:

- The kernel collection has 218 entries and unpacks to 82 MB. It contains 19 pointer-authentication calls followed by a wait,
  the count others report for 14.6.1 to 27.2.1.
- Placing it at its link address plus a multiple of 32 MB, with the trust cache just below and the device tree, boot
  arguments and RAM disk above, gives the slide that the kernel itself reports.
- With the 19 waits replaced by `nop`, the first of these calls no longer stops it.
- None of the Apple-only registers that the kernel's code mentions was touched up to the platform driver.
- The parts are small: 333 MB downloaded, of which 324 MB is the RAM disk; 465 MB unpacked.
