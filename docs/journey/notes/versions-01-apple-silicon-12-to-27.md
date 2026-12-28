# 146 kernels for a virtual Mac, read on Linux

26 December 2026. Until then only macOS 27.3.1 had started on our own monitor on Apple silicon. Before asking for a Mac we looked at every version that Apple still serves, on GitHub's Linux machines.

- **146 builds from 12.0.1 to 27.3.1 have a kernel for a virtual Mac.** No build of macOS 11 has one, so 11 needs another way.
- Our loader found its places in all 146 without a change: Apple has kept the kernel's layout since 2021.
- **Yet 12 and 13 wouldn't have started.** They read their arguments from another place, their PCI devices use interrupt lines and not messages, and 12.0 to 12.2 keep their settings in a form from the PowerPC years
  that ends the start if a checksum is wrong. Apple's public kernel source for each version told us.
- **Neither would our own first program on 12.** It takes one function, `host_get_io_main`, that is called `host_get_io_master` there. We had already found that on Intel, and the Apple silicon build used an older copy of the
  program. A script that compares our programs with each version's libraries found it in two minutes.
- Two dead ends: we took the updates' recovery disk for an ordinary disk image, and it is a patch to nothing; and for a while we thought that 15 and later only come encrypted. The updates have it plain.

All of this is reading. Which versions start is for a real Mac to show.

Sources: Apple's XNU source, Ambrosia's notes on its machine, a thread in Apple's developer forum and an Eclectic Light article about M4 hosts. The table is in `docs/apple-silicon-versions.md`.
