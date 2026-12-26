# Third-party software in macos-uvm

macos-uvm itself is licensed under the Apache License 2.0 (`macos-uvm-LICENSE.txt`).
The macos-uvm installer also puts these components on your Mac. Each keeps its own
licence; the texts are in this folder.

| Component | Installed as | Source | Licence |
|---|---|---|---|
| hyperkit / xhyve / bhyve (FreeBSD) | `libexec/macos-uvm/uvm-vmm-core` | github.com/moby/hyperkit at 3cb0d547, changed in `vmm/hv` of this project | BSD-2-Clause and BSD-3-Clause (`hyperkit.txt`; every file's own notice in `hyperkit-notices.txt`). `md5c.c` is derived from the RSA Data Security, Inc. MD5 Message-Digest Algorithm |
| edk2 (bhyve UEFI firmware, `OvmfPkg/Bhyve`) | `libexec/macos-uvm/firmware/BHYVE.fd` | github.com/tianocore/edk2 at 362814fc | BSD-2-Clause-Patent (`edk2.txt`, `edk2-OvmfPkg.txt`, `edk2-Bhyve.txt`); bundled submodules in `edk2-*.txt` |
| OpenCore (OpenCore.efi, BOOTx64.efi, OpenRuntime, OpenHfsPlus, ResetNvramEntry, ToggleSipEntry) | `libexec/macos-uvm/opencore.img` | github.com/acidanthera/OpenCorePkg, as shipped by github.com/kholia/OSX-KVM at 4c378a4b | BSD-3-Clause (`OpenCorePkg.txt`), built on edk2 (`edk2.txt`), with zlib by Jean-loup Gailly and Mark Adler, LZSS by Haruhiko Okumura and Apple's LZVN decoder (`Lilu-parts.txt`) |
| Lilu 1.6.8 | `opencore.img` | github.com/acidanthera/Lilu | BSD-3-Clause (`Lilu.txt`), with the Hacker Disassembler Engine (BSD-2-Clause) and Apple's LZVN decoder (BSD-3-Clause; both in `Lilu-parts.txt`) |
| VirtualSMC 1.3.3 | `opencore.img` | github.com/acidanthera/VirtualSMC | BSD-3-Clause (`VirtualSMC.txt`) |
| OpenCore configuration and SSDT-EC | `opencore.img` | OpenCorePkg's sample configuration and ACPI sample as set up by github.com/kholia/OSX-KVM at 4c378a4b, changed by `vmm/ci/mkopencore.py` | BSD-3-Clause for the samples (`OpenCorePkg.txt`); OSX-KVM states no licence for its changes |
| swift-argument-parser, swift-crypto, swift-asn1 | linked into `uvm` | github.com/apple | Apache-2.0 (`swift-*.txt`, `swift-*-NOTICE.txt`) |
| Yams, with libyaml in it | linked into `uvm` | github.com/jpsim/Yams, github.com/yaml/libyaml | MIT (`Yams.txt`, `libyaml.txt`) |
| Go's runtime and standard library | linked into `uvm-runner` and `gvproxy` | go.dev | BSD-3-Clause (`Go.txt`) |
| gvproxy (gvisor-tap-vsock v0.9.1), with gVisor and the other modules built into it | `libexec/macos-uvm/gvproxy` | github.com/containers/gvisor-tap-vsock, changed by `vmm/net/gvproxy` of this project | Apache-2.0 for gvproxy and gVisor; each module's own licence (`gvisor-tap-vsock.txt`) |

`opencore.img` holds only the drivers, kexts and ACPI tables that its
config.plist turns on.
