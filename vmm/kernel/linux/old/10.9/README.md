# macOS 10.9.5's kernel, built and started on Linux

`xnu-2422.115.4` (Darwin 13.4.0, commit d2a0abf2), x86_64, RELEASE. For testing our hand-over to the kernels of old releases; see
`../../README.md` for the 15.6 one and for the tools to install. PureDarwin, cmake and ninja aren't needed here.

    CCTOOLS=$PWD/cctools ./build.sh /tmp/k109                  # 85 s from nothing with 4 cores, 60 s of them the compiler
    CCTOOLS=$PWD/cctools ../../init/build.sh /tmp/k109/init
    RAW=1 SMP=4 INIT=/tmp/k109/init ../../boot/try.sh /tmp/k109

`RAW=1`: this kernel is entered as the plain file. Collections came with macOS 11.

It goes through the whole start to `UVM-INIT done` and the restart, with 1 to 16 processors and 2 to 8 GB, in QEMU without KVM.

## What differs from 15.6

| | |
|---|---|
| Source | One repository and `mig` (`bootstrap_cmds-86`, that year's). No `libfirehose`, availability tool, `iig`, trust caches, CTF |
| Language | `-std=gnu99` and `-std=gnu++98`; clang 18's defaults are newer. `-fwrapv`, `-fno-strict-aliasing` and `-fno-delete-null-pointer-checks` keep it from using what 2013's compiler didn't |
| corecrypto | The 20 headers have no licence at all, only "All rights reserved". `prepare.py` deletes them and puts in `../../open/corecrypto`, with `corecrypto/` over it |
| `uvm_crypto_register.c` | The function table of that time. `prepare.py` takes hashes, HMAC, AES and the DES stubs from `../../open/uvm_crypto.c`. Random numbers are the kernel's own (Yarrow) |
| `uvm_pthread.c` | The table of the first `pthread.kext`: threads in user space aren't there |
| `uvm_platform.cpp` | Finds the processors in ACPI's MADT, which this kernel leaves to AppleACPIPlatform |
| Code signing | Nothing to add: without AppleMobileFileIntegrity nothing is checked |
| mockfs | Of the two faults, only the base cut to 32 bits; it's read through the device, as for 15.6 |

Our code registers itself with constructors, which `OSRuntimeInitializeCPP` runs before the first driver and before BSD.

## Changes to Apple's source

`xnu.patch`, 3 files, for the compiler only:

- `osfmk/x86_64/idt64.s`: `movl` with a segment register and memory is now `movw`. It is the same instruction, which always moves 16 bits.
- `libkern/kxld/kxld_object.h`: a comma missing in an attribute.
- `osfmk/vm/vm_pageout.c`: `compute_pageout_gc_throttle` gets the parameter that its declaration has.

`prepare.py` changes `bsd/conf/MASTER.x86_64` (mockfs on), `mockfs_vfsops.c` (above), `iokit/KernelConfigTables.cpp` (our platform driver)
and the `conf/files` of three components. How the kernel takes its boot arguments, memory, processors and timers is untouched.

Left out: the symbol sets for kexts and the LLDB macros (`make build` instead of `make all`).

## What the hand-over must give this kernel

- **A processor model it knows.** CPUID leaf 1 must say family 6 and a model up to Haswell (15, 23, 26, 30, 31, 46, 37, 44, 47, 42, 45, 58, 62,
  60, 69, 70), and the vendor must be Intel. Otherwise it panics in `cpuid_set_info` (`osfmk/i386/cpuid.c:788`) before there is a console: nothing on
  the serial port, no restart. Changing the model number alone is enough: QEMU's Skylake and Icelake start with `model=60`.
- **MSR 0x35** (`cpuid.c:801` and `810`), read on Nehalem to Haswell right after that. 0 is fine, it then counts with CPUID. A general protection fault
  there comes before the kernel can take one. Merom and Penryn don't read it.
- **CPUID leaf 0x40000010** with both the TSC's and the bus's frequency, not only the first (`osfmk/i386/tsc.c:158`). Any VMM name will do. Without it the clock comes
  from `FSBFrequency` in `/efi/platform` times a ratio from MSR 0x198 (Penryn and older) or 0xCE and 0x194 (newer), and is wrong if these don't fit.
- `boot_args` version 2; the revision isn't looked at. `PhysicalMemorySize`, `FSBFrequency` and all fields after `keyStoreDataSize` aren't read.
  Memory comes from the EFI map, whose descriptor size may not be 0. `kslide` must be what the kernel was moved by (`i386_vm_init.c:198`).
- `random-seed` isn't read, `RAMDisk` in `/chosen/memory-map` is.
- x2APIC is off unless the boot arguments have `-x2apic`, even when the processor offers it (`lapic_native.c:269`).
