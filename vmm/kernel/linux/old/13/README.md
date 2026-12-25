# The kernel of macOS 13.6 (Darwin 22.6.0) on Linux

Apple's public `xnu-8796.141.3`, x86_64, RELEASE, built with clang 18 and started in QEMU, to test our direct entry into the kernel with an
older release. As for 15.6 (`../../README.md`), nothing of Apple's closed parts is used. It goes from the first line to our process 1 and
its restart, with 1, 4 and 8 processors, as a collection (`MH_FILESET`) made by `../../boot/mkcollection.py`.

    apt-get install clang-18 llvm-18 lld-18 g++ bison flex m4 unifdef original-awk cmake ninja-build tcsh qemu-system-x86 bc
    conda create -p cctools --override-channels -c conda-forge ld64_osx-64=956.6 cctools_osx-64=1030.6.3
    CCTOOLS=$PWD/cctools ./build.sh /tmp/k13
    CCTOOLS=$PWD/cctools ../../init/build.sh /tmp/k13/init
    SMP=4 INIT=/tmp/k13/init ../../boot/try.sh /tmp/k13

About 5 minutes with 4 processors, 630 MB.

## What differs from 15.6

The build is 15.6's: `../../../build-xnu.sh`, `../../setup.sh` and `../../open`. `../../open/mkpatch.sh` adds the same as there: `mockfs` on, its two
faults (both are here), our platform driver, our files, our corecrypto headers.

| | |
|---|---|
| `sources.sh` | Other tags, commits and version. `build-xnu.sh` reads it through `XNU_SOURCES` |
| `build.sh` | Puts `Availability.h` where the build of `libfirehose_kernel.a` finds it |
| `prepare.sh` | Adds to `mkpatch.sh`'s patch: `xnu.patch`, and from `../10.15` the helpers that corecrypto's headers defined inline then (`uvm_calls.c`, `cc_priv.add.h`) |
| `../common/` | As for 14.6 (`../14/README.md`): the SDK version (13.3), DriverKit's headers from this release's own `.iig` files, the check of the headers |

## `xnu.patch`

| File | Why |
|---|---|
| `iokit/KernelConfigTables.cpp` | A driver for `IOResources`, a plain `IOService`. Without any, the start takes 59 seconds instead of 2 (`!BSD` in the log). 14.6 doesn't wait: its own table has an entry for every `IOService` (`IOExclaveProxy`) |
| `bsd/sys/uio_internal.h` | clang 18 refuses an array of a type that is aligned to more than its size: aligns the array instead |
| `makedefs/MakeInc.def` | An option that clang 18 no longer knows |

## The licences

39 headers, all in `EXTERNAL_HEADERS/corecrypto`, have only corecrypto's internal use licence. Ours replace them. Compiled with Apple's headers and
with ours, for a comparison only, 321 of 327 object files are the same byte for byte. What the other six have: calls instead of inline code
(`corecrypto_aes`, `gss_krb5_mech`, `prng_random`), and C or a builtin instead of assembly or a shift (`ccsha256_ltc_compress`, `cc_cmp_safe`,
`ccdigest_final_64be`). The headers in `EXTERNAL_HEADERS/{CoreEntitlements,CoreTrust,img4,TrustCache}` are read by the compiler and say nothing
about a licence of their own, as in 15.6.

## Left out

What 15.6 leaves out, and a header for dyld that a Ruby script makes.

## The processor in QEMU

As for 14.6 (`../14/README.md`).
