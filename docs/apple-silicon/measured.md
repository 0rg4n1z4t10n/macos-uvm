# Measured on a real Apple silicon Mac

## Boot test 0.0.6: our first process answers a command

Pedro's M5 Max, macOS 26.7.2, 2026-12-24. Same guest, with our own first process in front of Apple's launchd. Milliseconds from the start
of our tool, five starts each, no network and no real disk.

| Start | Kernel entered | First program | Agent ready | First command answered |
|---|---|---|---|---|
| As 0.0.5 | 66 to 68 | 248 to 249 (one 136) | - | - |
| Image4 waits set to 0 | 63 to 69 | 139 to 145 | - | - |
| Disk mapped | 24 to 28 | 97 to 106 | - | - |
| Disk and kernel mapped | 6 (first 10) | 83 to 88 (first 168) | - | - |
| **Our first process, 4 processors, 4 GB** | **9** | **99 to 103** | **128 to 131** | **140 to 143** |
| Never interrupted for sampling | 9 | - | 128 to 131 | 140 to 143 |
| Own keys for each process | 9 to 10 | - | 126 to 131 | 137 to 143 |
| 1 processor | 9 | - | 131 to 132 | 143 to 144 |
| 2 processors | 9 to 12 | - | 127 to 134 | 139 to 146 |
| 2 GB | 9 | - | 125 to 128 | 136 to 140 |

- **30 of 30 starts with our first process answered**, in 136 to 146 ms.
- **What each change was worth:** no Image4 waits about 100 ms, disk mapped about 40, kernel mapped about 15.
- **Where the rest goes:** 9 ms until the kernel runs, about 90 in the kernel, 28 from the first program to the agent, 12 for the command.
- **No measurable difference:** number of processors, 2 or 4 GB, one key set for all or one for each process, sampling.
- **The start with every device of Apple's tree panicked** in the driver of the PCI bus's interrupts. That start had no PCI bus from us, so
  the test was wrong, not the tree. The whole tree must always come with our bus.

## The real base, under emulation only

Apple's recovery system 27.3.1 as the base, on GitHub's Macs under QEMU, where times mean nothing. It answers commands with the base mapped
as a RAM disk and with the base on our disk device. With our network card and gvproxy it gets an address and fetches pages over http and
https. Two extra disks are mounted as layers, their folders are on the agent's PATH, and a program with only an ad hoc signature runs from
one.

## Boot test 0.0.5

Boot test 0.0.5 on Pedro's Mac, 2026-12-24: M5 Max, 128 GB, macOS 26.7.2. Guest: Apple's kernel from macOS 27.3.1 with recovery's RAM
disk. "First program" is the first instruction of macOS's own launchd. No command of ours ran in the guest yet.

| Milliseconds, 4 processors, 4 GB | On battery, low power mode | Plugged in, high power mode |
|---|---|---|
| Our tool starts, places kernel and disk by copying | 78 to 79 | 60 to 62 |
| The same with the disk mapped | 22 to 26 | 16 to 18 |
| From there to entering the kernel | 4 | 3 to 4 |
| Kernel to first program | 106, 210, 210 | 182, 186, 179 |
| Kernel to first program, 1 processor, 2 GB | 209, 101, 205 | 173, 175, 173 |
| **Total, disk mapped** | **241 to 245** | **201 to 203** |

- **Nothing in Hypervisor.framework stands in the way.** The public entitlement and an ad hoc signature were enough. Creating the VM takes
  0.2 ms, one trip out of the guest 0.86 µs.
- **Quiet starts fall into two groups about 100 ms apart.** One of 18 was fast when plugged in (76 ms), four of 18 on battery. The profile
  has the first processor waiting for 59% of a slow start.
- **The cause, confirmed under emulation:** at each start the `Image4` driver writes about ten settings and looks every 10 ms whether the
  write is done. The start with a log shows gaps of 10.07 ms there. A fast start is one where each write was done at the first look
  (inferred from the driver's code). With the wait set to 0 in memory, no write needed a second look.
- **Per-process keys stopped at once** in 0.0.5: the kernel asked for the default keys (call `0xc1000001`), which our monitor didn't answer.
  XNU's document on these calls gives the answer: default A key, B key, user diversifier and G key in `x1` to `x4`.
- **"Fewer checks" was mislabelled.** Its options were in the wrong order, so it started the variant with every device listed. That one
  restarts after about 80 ms, twice out of two. It says nothing about fewer checks. The next version compares each start with its label.
- **After the first program, Apple's launchd is slow in this setup:** its first job starts after about 0.2 s more, the restore tool after
  0.4 s. With the log on, so these are upper limits.
