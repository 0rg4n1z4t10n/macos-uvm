# Measured on a real Apple silicon Mac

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
