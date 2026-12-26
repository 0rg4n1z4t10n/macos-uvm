# The test app, built on Linux

`build.sh` runs on Linux too and makes the same DMG in a few seconds. It needs clang or gcc, python3 and zig 0.15.2 (`python3 -m pip install ziglang==0.15.2`).
Nothing of Apple's SDK is used, because its licence is for Macs only.

| | |
|---|---|
| `bin/clang` | zig's compiler, with its headers for macOS's libc and `include/` |
| `include/` | our own declarations of what the programs call in Apple's frameworks: names, types and values, no text of Apple's. A call to something new needs a line here |
| `symbols.txt`, `stubs.py` | the names of Apple's libraries that the linker has to know. A new name needs its library's line: Apple's documentation names the framework |
| `bin/codesign` | ad hoc signatures of programs and of the app, in Apple's format |
| `bin/hdiutil` | the compressed disk image. hostfs writes its HFS+ volume |
| `bin/lipo` | takes one part out of a program for several processors |
| `parts`, `parts.sh` | uvm-init and uvm-net (arm64e, which neither zig nor LLVM's linker makes) and uvm-base-key (Swift): kept from our last build on a Mac, together with a checksum of their sources. When those change, a Mac has to build them once |
| `check/mac.sh` | on a Mac: the compiler makes the same code with our declarations as with Apple's, our values are Apple's, and macOS accepts the disk image, the signatures and the window |

The window (`app/App.m`) is Objective-C for this reason.
