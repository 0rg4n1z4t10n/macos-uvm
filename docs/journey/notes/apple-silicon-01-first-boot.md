# Apple silicon: Apple's kernel without Apple's firmware

2026-12-24. Mac figures: the owner's M5 Max, macOS 26.7.2, guest 27.3.1. Reasons: [decisions](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon/decisions.md), what stopped
the kernel, in order: [direct-boot-notes](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon/direct-boot-notes.md), all figures: [measured](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon/measured.md).

- **Goal:** put Apple's own VM kernel in memory and jump to it, without the boot ROM and the two iBoot stages that Virtualization.framework always runs.
- **How we worked:** GitHub's Apple silicon Macs refuse Hypervisor.framework (0xfae9400f). So the kernel first ran there under QEMU without
  acceleration, where times mean nothing, and only finished test apps went to a real Mac.
- **What was missing, each found by the next stop:** the machine's identity and boot nonce for the signature checker, a random seed, an empty settings
  store, the trust cache below the kernel, an AES engine for the key store.
- **First start on a real Mac (0.0.5):** the kernel reached launchd in 201 to 203 ms with the disk mapped. The public entitlement was enough.
- **The 100 ms that came and went:** quiet starts fell into two groups 100 ms apart. A profile showed the first processor waiting for 59% of a slow start.
  Cause: the `Image4` driver writes about ten settings and looks only every 10 ms whether each is done. **Wrong guess:** filling the settings in
  advance; the driver writes them all again. **Cure:** the wait set to 0 in the loaded copy.
- **Our own process 1 (0.0.6):** first command after 140 to 143 ms, 30 of 30 starts. No Image4 wait was worth about 100 ms, a mapped disk 40, a mapped
  kernel 15. Processors, memory size and key mode made no difference we could measure.
- **A mistake of ours:** the start "with every device" panicked, and we first read it as "fewer checks", because the labels were in the wrong order.
