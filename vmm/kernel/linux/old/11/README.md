# The kernel of macOS 11.7 (Darwin 20.6.0) on Linux

Apple's public `xnu-7195.141.2`, x86_64, RELEASE, built with clang 18 and started in QEMU, as for 15.6 (`../../README.md`). Nothing of Apple's closed
parts is used. It goes from the first line to our process 1 and its restart, with 1, 2, 4 and 8 processors. `../12` is built by the same scripts.

    apt-get install clang-18 llvm-18 lld-18 g++ bison flex m4 unifdef original-awk qemu-system-x86 bc
    conda create -p cctools --override-channels -c conda-forge ld64_osx-64=956.6 cctools_osx-64=1030.6.3
    CCTOOLS=$PWD/cctools ./build.sh /tmp/k11
    CCTOOLS=$PWD/cctools ../../init/build.sh /tmp/k11/init
    SMP=4 INIT=/tmp/k11/init ../../boot/try.sh /tmp/k11

3 to 4.5 minutes with 4 processors, 460 MB. This is the first release with kernel collections, and `mkcollection.py` makes one for it as it does for 15.6. The plain
kernel starts too (`RAW=1`). `serial=3` alone is enough for output on the serial port.

## What differs from 15.6

| | |
|---|---|
| `sources.sh` | The sources by tag and commit, and the header folders to delete. `../12` has its own |
| `build.sh` | The whole build, for the release in `RELEASE` |
| `prepare.sh` | Changes the checkout: our headers, our files, `xnu.patch` |
| `corecrypto/ccmd4.h` | The one header that 10.15 doesn't need |
| `uvm/uvm_resources.cpp` | A driver for `IOResources`. Without any, the root device is only looked for after 30 seconds |

From `../10.15` come `check.sh`, `iig.sh`, the end of `uvm_crypto.c` with the shorter table of functions, `uvm_calls.c` and the names in corecrypto's headers that
15.6 no longer uses. From `../../open` come the random numbers, pthread and the platform driver, unchanged. This release has `STARTUP` hooks, so they register themselves.

`uvm_trust.c` isn't needed: nothing on x86_64 calls AppleImage4 or CoreTrust, and AppleMobileFileIntegrity is asked only through hooks.

## The licences

The 31 files of `EXTERNAL_HEADERS/corecrypto` have only corecrypto's licence for internal use. Those of `img4` (7) and `coretrust` (1) have none, or
"All rights reserved". `prepare.sh` deletes all three folders, and `../10.15/check.sh` stops the build if the compiler read a file with the content of one. All of
`osfmk/corecrypto` is under the Apple Public Source License here.

## `xnu.patch`

| File | Why |
|---|---|
| `config/MASTER.x86_64` | Turns `mockfs` on |
| `bsd/miscfs/mockfs/mockfs_vfsops.c` | The fault of 15.6: the device's address is cut to 32 bits. Its other fault isn't here yet |
| `iokit/KernelConfigTables.cpp` | Our two drivers |
| `libkern/conf/files`, `config/Libkern.exports` | Without img4 and CoreTrust, which only wait for a kext to register |
| `osfmk/kern/startup.h` | `STARTUP_RANK_NTH` and `STARTUP_RANK_LATE_NTH` name a type that doesn't exist. Nothing of Apple's uses them here; fixed as in macOS 12 |
| `osfmk/ipc/mach_kernelrpc.c` | clang 18 wants a constant for the size of an array |
| `makedefs/MakeInc.def` | An option that clang 18 no longer knows |
| `Makefile` | Leaves out the debugger's macros, as for 10.15 |

## Left out

Besides what 15.6 leaves out: compact type information for DTrace, the debugger's macros, link time optimization.

## In QEMU

- Without KVM, use a model that the kernel takes for a Penryn, like the default of `qemu.sh`. With `IvyBridge` `tsc_init` divides by the clock's ratio, which QEMU
  gives as 0, before the first output. The hypervisor's leaf 0x40000010 (KVM, our VMM) avoids it.
- On a busy machine without KVM about one start in ten panics in `commpage_update_mach_approximate_time`. That is a fault of Apple's, in 12 and 15.6 as well:
  `commpage_populate_one` publishes the page's address before its first write, that write still takes a page fault, and a timer interrupt that ends the thread's time slice
  in between writes to the page too, where the kernel can't handle a fault. All 92 panics in 800 starts, with four at a time on 4 processors, were this one.
