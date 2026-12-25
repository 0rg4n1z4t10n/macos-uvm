# The kernel of macOS 10.15.7 (Darwin 19.6.0) on Linux

Apple's public `xnu-6153.141.1`, x86_64, RELEASE, built with clang 18 and started in QEMU, to test our direct entry into the kernel with an
older release. As for 15.6 (`../../README.md`), nothing of Apple's closed parts is used. It goes from the first line to our process 1,
with 1, 2, 4 and 8 processors.

    apt-get install clang-18 llvm-18 lld-18 g++ bison flex m4 unifdef original-awk qemu-system-x86 bc
    conda create -p cctools --override-channels -c conda-forge ld64_osx-64=956.6 cctools_osx-64=1030.6.3
    CCTOOLS=$PWD/cctools ./build.sh /tmp/k15
    CCTOOLS=$PWD/cctools ../../init/build.sh /tmp/k15/init
    RAW=1 SMP=4 INIT=/tmp/k15/init ../../boot/try.sh /tmp/k15

About 5 minutes with 4 processors, 450 MB. `RAW=1`: this release has no kernel collections, its kernel is a plain file.

## What differs from 15.6

| | |
|---|---|
| `build.sh` | The whole build. The sources are pinned by commit in its first lines |
| `prepare.sh` | Changes the checkout: our headers, our files, `xnu.patch` |
| `check.sh` | Stops the build if the compiler read one of the headers without an open licence. Runs at the end of each build |
| `iig.sh` | DriverKit's headers are made here from this release's own `.iig` files, with PureDarwin's `iig-tools` (BSD licence). PureDarwin itself isn't needed |
| `corecrypto/` | What the older source wants from corecrypto's headers beyond `../../open/corecrypto`. `cc_priv.add.h` goes to the end of `cc_priv.h` |
| `uvm/crypto_tail.c`, `uvm/prng_tail.c` | Take the place of the end of `../../open/uvm_crypto.c` and `uvm_prng.c`: another table of functions, a buffer of noise instead of a function |
| `uvm/uvm_calls.c` | Small functions that were inline in corecrypto's headers then |
| `uvm/uvm_start.c` | Registers all that. There is no `STARTUP` for it yet, so it is a constructor of the kernel, run when IOKit starts |
| `uvm/uvm_platform.cpp` | The platform driver. It counts the processors itself, from the ACPI table that the device tree names |

`uvm_trust.c` isn't needed: this kernel asks AppleMobileFileIntegrity only through hooks, and without it everything is allowed.

## The licences

`EXTERNAL_HEADERS/corecrypto` (35 files) says only "All rights reserved" in this release, and `EXTERNAL_HEADERS/img4` (5 files) says
nothing. `prepare.sh` deletes both. Ours replace the first; nothing needs the second on x86_64 once `libkern/img4/interface.c`, a place for
AppleImage4 to register, is out of the build. All of `osfmk/corecrypto` is under the Apple Public Source License here.

## `xnu.patch`

| File | Why |
|---|---|
| `config/MASTER.x86_64` | Turns `mockfs` on |
| `bsd/miscfs/mockfs/mockfs_vfsops.c` | The fault of 15.6: the device's address is cut to 32 bits, and the kernel panics at the first lookup. Its other fault isn't here yet |
| `iokit/KernelConfigTables.cpp` | Our platform driver, and `UVMResources`: without any driver for `IOResources` the root device is only looked for after 30 seconds |
| `libkern/conf/files`, `config/Libkern.exports` | Without img4 |
| `osfmk/i386/hw_defs.h` | Three constants that the published source uses and lacks |
| `bsd/nfs/nfs_node.c` | A variable that the published source uses and doesn't declare |
| `osfmk/ipc/mach_kernelrpc.c`, `iokit/Kernel/IOPMrootDomain.cpp` | clang 18 is stricter: a constant that must be one, `NULL` for a `bool` |
| `iokit/Kernel/IOUserServer.cpp` | `Create_Call` is a function that only Apple's `iig` makes; calls the implementation behind it |
| `makedefs/MakeInc.def` | An option that clang 18 no longer knows |
| `Makefile`, `bsd/kern/makekdebugevents.py` | Python 2: leaves out the debugger's macros, ports the other script |

`prepare.sh` also lets scripts for `sh` run in bash, as macOS does.

## Left out

Besides what 15.6 leaves out: compact type information for DTrace, the debugger's macros, link time optimization, RC4 (nothing uses it).

## The processor in QEMU

Without KVM, use a model that the kernel takes for a Penryn. With `IvyBridge` or `SandyBridge` it reads the clock's ratio from an MSR
that QEMU answers with 0, and divides by it (`tsc_init`, before the first output). With the hypervisor's leaf 0x40000010 (KVM, our VMM) it never gets there.
`CPU=Haswell-noTSX,model=23` starts and brings AVX and the rest.
