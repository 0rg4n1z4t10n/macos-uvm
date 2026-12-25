# macOS 10.13.6's kernel, built and started on Linux

`xnu-4570.71.2` (Darwin 17.7.0), x86_64, RELEASE, to test our direct entry into the kernel with an older release. As for 15.6
(`../../README.md`), nothing of Apple's closed parts is used.

    apt-get install clang-18 llvm-18 lld-18 gcc bison flex m4 unifdef original-awk tcsh perl qemu-system-x86 bc
    conda create -p cctools --override-channels -c conda-forge ld64_osx-64=956.6 cctools_osx-64=1030.6.3
    CCTOOLS=$PWD/cctools ./build.sh /tmp/k13                   # 2 minutes from nothing with 4 processors, 460 MB
    CCTOOLS=$PWD/cctools ../../init/build.sh /tmp/k13/init
    RAW=1 SMP=4 INIT=/tmp/k13/init ../../boot/try.sh /tmp/k13

`RAW=1`: this kernel is entered as the plain file. Collections came with macOS 11.

It goes from the first line to `UVM-INIT done` and the restart in 2 seconds, in QEMU without KVM: with 1, 4 and 16 processors, 512 MB to 8 GB,
with Penryn's features and with those of Ivy Bridge, Haswell and Skylake. Our process 1's tests of memory (`uvm_touch=1`, `uvm_press=1`) pass.

## What differs from 15.6

| | |
|---|---|
| `build.sh` | The whole build. The sources are pinned by tag and commit in its first lines: `xnu`, `mig`, the availability list, `libdispatch` (for `libfirehose_kernel.a`) and one header of `libplatform`. No PureDarwin, no trust caches |
| `corecrypto/` | What this release wants from corecrypto's headers beyond `../../open/corecrypto`, over which these files are copied |
| `uvm_crypto_tail.c` | Takes the place of the end of `../../open/uvm_crypto.c`: the function table of 2017 and small functions that were inline in corecrypto's headers |
| `uvm_pthread.c` | The function table of that `pthread.kext`: no threads in user space |
| `uvm_platform.cpp` | The platform driver. It finds the processors in ACPI's MADT, which this kernel leaves to AppleACPIPlatform |
| Random numbers | The kernel's own (HMAC DRBG and Yarrow), all in the open source. `uvm_prng.c` isn't needed |
| Code signing | `uvm_trust.c` isn't needed: without AppleMobileFileIntegrity nothing is checked |
| mockfs | Of the two faults, only the base cut to 32 bits |

There is no `STARTUP` for functions yet: ours are registered by a constructor in `uvm_platform.cpp`, before the first driver and before BSD.

`build.sh` also adds two entries to `iokit/KernelConfigTables.cpp`: our platform driver, and one for `IOResources` (see below).

**Licences.** The 33 headers of `EXTERNAL_HEADERS/corecrypto` say only "All rights reserved". `build.sh` deletes them, puts ours there, and
fails at the end if one of them, by content, is among the files that the compiler read or in a folder where it looks. All of
`osfmk/corecrypto` is under the Apple Public Source License here.

## `xnu.patch`

| File | Why |
|---|---|
| `osfmk/x86_64/idt64.s` | clang 18 takes no `movl` between a segment register and memory. `movw` stores the same 16 bits |
| `osfmk/vm/vm_object.c` | A structure with a `const` member can't be assigned any more: `memcpy` |
| `osfmk/i386/locks_i386.c` | The lock is a packed structure, so clang 18 calls a library for an atomic load. A cast hides that; the lock is aligned |
| `bsd/net/if_ipsec.c` | The published source uses a field that it leaves out |
| `bsd/miscfs/mockfs/mockfs_vfsops.c` | The fault above: read through the device |
| `bsd/kern/makekdebugevents.py` | Python 2 |
| `config/newvers.pl` | Takes the date from outside, so that builds can be compared |

Scripts for `sh` run in bash, as on macOS. `-fwrapv`, `-fno-strict-aliasing` and `-fno-delete-null-pointer-checks` keep clang 18 from using
what 2017's compiler didn't. How the kernel takes its boot arguments, page tables, timers, processors and memory is untouched.

Left out: type information for DTrace (CTF), the check of the debugger's macros, link time optimization.

## What the hand-over must give this kernel

- **A plain kernel's entry.** The file is an `MH_EXECUTE`, and its entry (`LC_UNIXTHREAD`) isn't the lowest address: 0x191000 here, with the
  kernel from 0x100000 on.
- **A processor it knows.** Vendor Intel, family 6 and one of the models 23, 26, 30, 31, 46, 37, 44, 47, 42, 45, 58, 62, 60, 63, 69, 70, 61, 71, 78, 94,
  85, 142, 158. Otherwise it panics in `cpuid_set_info` (`osfmk/i386/cpuid.c:834`), before there is a console: nothing on the serial port.
- **CPUID leaf 0x40000010 with both frequencies**, TSC and bus (`osfmk/i386/tsc.c:148`). Without it, Skylake and Kaby Lake need leaf 0x15 and the others
  MSR 0xCE; when these are 0 the kernel divides by 0 before there is a console. Only as a Penryn does it start without (MSR 0x198).
- `random-seed` of 64 bytes in `/chosen`, or it panics (`osfmk/prng/random.c`).
- `boot_args`: version 2, the same offsets as 15.6's up to `apfsDataSize`. What came later is reserved.
- x2APIC only with `-x2apic` among the boot arguments (`osfmk/i386/lapic_native.c:271`). Otherwise each access to the APIC goes through memory.
- **A driver that matches `IOResources`**, any one. Without it the root device is only looked for after 30 seconds, with `!BSD` in the log
  (`iokit/bsddev/IOKitBSDInit.cpp:388`, `doServiceMatch` in `iokit/Kernel/IOService.cpp`). Apple's set of drivers has many; a trimmed one must keep one.

## A race in the kernel

2 of 120 starts in QEMU without KVM ended in a panic, `Kernel trap ... type 14` in `commpage_update_mach_approximate_time`. Apple's
`commpage_populate_one` (`osfmk/i386/commpage/commpage.c:447`) makes the page's address known before the first write to it has made it writable. When the
quantum of the thread ends in between, the timer interrupt writes there. The window is one page fault long, so a slow machine meets it more often. Not changed here.

## The processor in QEMU

Without KVM there is no leaf 0x40000010, so use a model that the kernel takes for a Penryn: the default, or for more features `CPU=Haswell-noTSX,vendor=GenuineIntel,model=23`.
