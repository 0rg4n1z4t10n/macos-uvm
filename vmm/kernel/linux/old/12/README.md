# The kernel of macOS 12.7 (Darwin 21.6.0) on Linux

Apple's public `xnu-8020.140.41`, x86_64, RELEASE, built with clang 18 and started in QEMU. It goes from the first line to our process 1 and its restart, with 1, 2, 4 and 8
processors. `../11/README.md` says how to build and start it, and what holds for both; here `build.sh` uses the scripts there with this folder's `sources.sh` and `xnu.patch`.

    CCTOOLS=$PWD/cctools ./build.sh /tmp/k12
    CCTOOLS=$PWD/cctools ../../init/build.sh /tmp/k12/init
    SMP=4 INIT=/tmp/k12/init ../../boot/try.sh /tmp/k12

4.5 to 6 minutes with 4 processors, 530 MB. The kernel starts only from a collection: as a plain file (`RAW=1`) it panics in `kalloc_type_view_parse`, as designed.

## What differs from 11

`xnu.patch` has the same changes, without those of `startup.h` and libkern, and these:

| File | Why |
|---|---|
| `bsd/miscfs/mockfs/mockfs_fsnode.c` | The other fault of 15.6: allocates and frees the size of a pointer instead of the structure's |
| `bsd/sys/uio_internal.h` | clang 18 refuses arrays of a type that is smaller than its alignment. Aligns the array instead of its bytes |
| `iokit/Kernel/IOBufferMemoryDescriptor.cpp` | `NULL` for a `bool` |

`uvm_trust.c` isn't needed: the kernel calls AppleMobileFileIntegrity only for programs whose entitlements that kext has read. So `amfi` stays empty, and no program has entitlements.

## The licences

The 32 files of `EXTERNAL_HEADERS/corecrypto` have only corecrypto's licence for internal use. `prepare.sh` replaces them with ours, and the build stops if the compiler read
one. As in 15.6, the headers in `img4`, `coretrust` and `CoreEntitlements` stay, and the compiler reads 20 of them: Apple published them with the kernel, but they name no licence. The
one of `coretrust` says "All rights reserved".
