# macOS 11.3 starts

2026-12-27, between 15:58Z and 16:47Z. Details: [research](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-2fb9xf/docs/research/virtualmac1-1.md), scripts in `compat/virtualmac1`.

- **The task:** Apple left a VM kernel on 11.3's disk, but never joined it with its drivers. Without that it can't start.
- **Our own linker:** 780 lines that lay a kernel and its drivers out in one file, as Apple's tool does. The test was a kernel that Apple did join, the M1's of the same release: 65,500,222 bytes of code and data in 343 parts, and at first tens of thousands wrong, at the end none.
- **What hid the last faults:** settings that apply to one processor type only, drivers that name only a part of their libraries, one function with two names.
- **One driver can't be joined:** the key store for VMs asks for seven names that 11.3 doesn't have. Perhaps that's why Apple took the kernel out again in 11.4 (our guess). The seven fail with an error now, and the driver starts.
- **Three starts on Pedro's Mac, four minutes:** the first stopped at the interrupt driver after 98 ms, which wanted a list of processors. The second mounted the recovery disk and ran out of kernel addresses, because this kernel is laid out like an iPhone's. The third reached Apple's launchd, first program after 0.13 s.
- **Worth keeping:** nearly all of it was checked on Linux without running a line of Apple's code, so the Mac was needed for the starts only.
- **Dead end:** the mirror of Apple's debug kits starts at macOS 13.0.
