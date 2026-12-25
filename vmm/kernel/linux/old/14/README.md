# The kernel of macOS 14.6 (Darwin 23.6.0) on Linux

Apple's public `xnu-10063.141.1`, x86_64, RELEASE, built with clang 18 and started in QEMU, to test our direct entry into the kernel with an
older release. As for 15.6 (`../../README.md`), nothing of Apple's closed parts is used. It goes from the first line to our process 1 and
its restart, with 1, 4 and 8 processors, as a collection (`MH_FILESET`) made by `../../boot/mkcollection.py`.

    apt-get install clang-18 llvm-18 lld-18 g++ bison flex m4 unifdef original-awk cmake ninja-build tcsh qemu-system-x86 bc
    conda create -p cctools --override-channels -c conda-forge ld64_osx-64=956.6 cctools_osx-64=1030.6.3
    CCTOOLS=$PWD/cctools ./build.sh /tmp/k14
    CCTOOLS=$PWD/cctools ../../init/build.sh /tmp/k14/init
    SMP=4 INIT=/tmp/k14/init ../../boot/try.sh /tmp/k14

About 6 minutes with 4 processors, 700 MB.

## What differs from 15.6

The build is 15.6's: `../../../build-xnu.sh`, `../../setup.sh` and `../../open`. No source file is changed beyond what
`../../open/mkpatch.sh` does for 15.6 too: `mockfs` on, its two faults (both are here), our platform driver, our files, our corecrypto headers.

| | |
|---|---|
| `sources.sh` | Other tags, commits and version. `build-xnu.sh` reads it through `XNU_SOURCES` |
| `build.sh` | Copies 21 headers from `iokit/IOKit`, `libkern` and `osfmk` to `iokit/DriverKit`. They were links in Apple's tree and are missing in the published one; in 15.6 they are there, with the same content as their originals |
| `../common/setup.sh` | `../../setup.sh`, for this release's SDK version (14.5, the last one its availability headers know) |
| `../common/iig.sh` | DriverKit's headers are made from this release's own `.iig` files, with PureDarwin's `iig-tools` (BSD licence). PureDarwin itself isn't needed |
| `../common/check.sh` | Stops the build if the compiler read one of the headers with corecrypto's internal use licence. Runs at the end of each build |

## The licences

As in 15.6: 41 headers in `EXTERNAL_HEADERS/corecrypto` and two in `osfmk/corecrypto` have only the internal use licence. Ours replace them.
Compiled with Apple's headers and with ours, for a comparison only, 348 of 350 object files are the same byte for byte; the other two swap bytes
with a compiler builtin. The headers in `EXTERNAL_HEADERS/{CoreEntitlements,CoreTrust,img4,image4}` and the trust cache headers (from 13.6's
source) are read by the compiler and say nothing about a licence of their own, as in 15.6.

## Left out

What 15.6 leaves out.

## The processor in QEMU

Without KVM, use a model that the kernel takes for a Penryn, as `../../boot/qemu.sh` does. With `IvyBridge` or model 158 it takes the clock's ratio
from an MSR that QEMU answers with 0, and divides by it (`tsc_init`, before the first output). 15.6 does the same. With the hypervisor's leaf
0x40000010 (KVM, our VMM) it never gets there.
