# Direct boot notes: what Apple's kernel needed from our loader

Our own runs, 2026-12-24. Kernel: macOS 27.3.1 (26C91), `RELEASE_ARM64_VMAPPLE`, xnu-13432.61.2, from Apple's restore image.
Machine: QEMU's `virt` in emulation on a hosted Apple silicon Mac, 4 GB, one CPU and four. Emulated times say nothing about real ones.
Code: [`arm64-boot-test/`](../../arm64-boot-test/README.md).

| Point reached | What stopped it | What fixed it |
|---|---|---|
| Version banner, memory set up, "iBoot version" | An endless loop: the boot progress bar is placed by the screen's height, which is 0 without a screen | Boot argument `-noprogress` |
| Platform driver | Panic "NVRAM size is 0 bytes" | An empty settings store in `/chosen`: `nvram-proxy-data` (V3 format, 64 KB), `nvram-bank-size`, `nvram-bank-count`, `nvram-current-bank`, `nvram-raw` |
| Security policy | Panic "failed to init ignition blob" from AppleImage4 | `/chosen/manifest-properties` with `ECID` (the chip number) and `BNCH` (the nonce's hash) |
| Interrupt controller driver | Panic "Failed to map GICD registers", only on QEMU's `virt`: its controller lies below the range that Apple's tree gives for devices | The rig changes the range. Our monitor uses Apple's addresses |
| RAM disk mounted as root | An endless wait for the AES engine: the key store wants a key encrypted at its first start | An AES engine ([`src/aes.c`](../../arm64-boot-test/src/aes.c)). The tree's `aes` node stays |
| Every device of Apple's tree listed | Panic in `AppleVirtualPlatformPCIEMSIController` | The interrupt controller's third register range, which our loader had dropped |
| Our own first process | Nothing: `uvm-init` runs as `/sbin/launchd` once its code hash is in the static trust cache | |
| The vsock device | The driver matches PCI only, and writes to 64-bit registers in halves | Our PCI host, with the bus and window addresses from Apple's tree |
| **A command answers over vsock**: "hello from macOS", status 0 | nothing | |
| **launchd runs** and starts `kernelmanagerd`, `syslogd` and `restored_external` | nothing | |
| Root on our disk device | Panic "rootvp not authenticated" | One branch after that check skipped in memory. A RAM disk needs no change |
| The base mapped as a RAM disk | Panics "inconsistent DRAM size" and "total memory size … below" | The guest's memory counts the disk, in the tree and in the arguments alike |
| Windows | An empty RAM disk and lost layers after launchd took over | Two of Apple's scripts left out; launchd waits for the layers |

Confirmed on the way:

- The kernel collection has 218 entries and unpacks to 82 MB. It contains 19 pointer-authentication calls followed by a wait,
  the count others report for 14.6.1 to 27.2.1.
- Placing it at its link address plus a multiple of 32 MB, with the trust cache just below and the device tree, boot
  arguments and RAM disk above, gives the slide that the kernel itself reports.
- With the 19 waits replaced by `nop`, the first of these calls no longer stops it.
- None of the Apple-only registers that the kernel's code mentions was touched up to the platform driver.
- The parts are small: 333 MB downloaded, of which 324 MB is the RAM disk; 465 MB unpacked.
- Device registers that nothing emulates may read as zero and ignore writes, as long as the access itself doesn't fail.
  One write to 0x4ffff8 always happens, as others report.
- The AES engine gets about 220 commands up to launchd. Most are 16-byte blocks.
- Four CPUs start through PSCI with the same loader. So does a boot with `serial=0`, which prints nothing.
- Not covered: Hypervisor.framework itself. Hosted Macs refuse it, so the monitor, the pointer-authentication keys and all
  timings still wait for a real Mac.
