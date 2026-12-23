# Third-party software in macos-uvm

The macos-uvm installer puts these components on your Mac. Each keeps its own
licence; the texts are in this folder.

| Component | Installed as | Source | Licence |
|---|---|---|---|
| hyperkit / xhyve / bhyve (FreeBSD) | `libexec/macos-uvm/uvm-vmm-core` | github.com/moby/hyperkit at 3cb0d547, changed in `vmm/hv` of this project | BSD-2-Clause and BSD-3-Clause (`hyperkit.txt`, each file's header) |
| edk2 (bhyve UEFI firmware, `OvmfPkg/Bhyve`) | `libexec/macos-uvm/firmware/BHYVE.fd` | github.com/tianocore/edk2 at 362814fc | BSD-2-Clause-Patent (`edk2.txt`); bundled submodules in `edk2-*.txt` |
| OpenCore (OpenCore.efi, BOOTx64.efi, OpenRuntime, OpenHfsPlus, ResetNvramEntry, ToggleSipEntry) | `libexec/macos-uvm/opencore.img` | github.com/acidanthera/OpenCorePkg, as shipped by github.com/kholia/OSX-KVM at 4c378a4b | BSD-3-Clause (`OpenCorePkg.txt`) |
| Lilu 1.6.8 | `opencore.img` | github.com/acidanthera/Lilu | BSD-3-Clause (`Lilu.txt`) |
| VirtualSMC 1.3.3 | `opencore.img` | github.com/acidanthera/VirtualSMC | BSD-3-Clause (`VirtualSMC.txt`) |
| OpenCore configuration and SSDT-EC | `opencore.img` | github.com/kholia/OSX-KVM at 4c378a4b, changed by `vmm/ci/mkopencore.py` | OSX-KVM has no licence file; SSDT-EC follows OpenCorePkg's ACPI samples (BSD-3-Clause) |
| swift-argument-parser, swift-crypto, swift-asn1 | linked into `uvm` | github.com/apple | Apache-2.0 (`swift-*.txt`) |
| Yams | linked into `uvm` | github.com/jpsim/Yams | MIT (`Yams.txt`) |

`opencore.img` holds only the drivers, kexts and ACPI tables that its
config.plist turns on.
