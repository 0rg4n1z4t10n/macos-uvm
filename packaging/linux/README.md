# The PKG, built on Linux

`scripts/package.sh` builds the PKG on Linux too, with this folder's `bin` in place of a Mac's tools. It takes about 12 seconds after the first time.

```
python3 -m pip install ziglang==0.15.2
sudo apt-get install -y mtools
packaging/linux/swift-parts.py parts
SWIFT_PARTS=$PWD/parts UVM_REQUIRE_VMM=1 FW_DIR=$PWD/fw OSXKVM=$PWD/osx-kvm scripts/package.sh
```

| Here | On a Mac | How |
|---|---|---|
| `bin/clang` | Xcode's compiler | [zig](https://ziglang.org) with its headers for macOS; Apple's frameworks declared in `include`, `stubs` and `vmm/hv/linux-check` |
| `bin/ld` | the linker for `uvm-pid1`, which runs without dyld | our own, for one object file |
| `bin/codesign`, `bin/lipo` | the same names | our own; signatures fit Apple's format, ad hoc only |
| `bin/hdiutil` | writes `opencore.img` | [mtools](https://www.gnu.org/software/mtools/) fills the FAT disk |
| `../pkg.py` | `pkgbuild` and `productbuild` | our own, written from a PKG that a Mac made |
| `bin/swift`, `bin/swiftc` | Swift with Apple's SDK | nothing is compiled: `swift-parts.py` takes `uvm`, `uvm-agent` and `uvm-vmm` from the newest PKG that a Mac built from the same sources |

No file of Apple's is needed or used.

**The version** is part of `uvm` itself. When only `VERSION` changed since the Mac's build, `uvm --version` still says the older one, so a release needs one Mac build after its version is set.

`../check.py PKG VERSION` checks any PKG, a Mac's as well: every file and licence is there, the list fits the files, programs are signed, have their entitlements and load only macOS's own libraries, and nothing of Apple's is in it. `scripts/package.sh` runs it at its end.

**What it can't tell:** whether Installer takes the PKG and the programs run. That needs a Mac: `mac-trial.sh` tries it at the end of a release's check on macOS 26, together with Swift programs that were compiled on Linux. Neither the release nor its other checks wait for it.
