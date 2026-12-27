# Reading Apple's public files for VirtualMac1,1

Scripts behind [the research](../../docs/research/virtualmac1-1.md). They read parts of Apple's restore images and updates by range, on Linux, run nothing of them and keep nothing of them.
A push that changes `request.json` runs its commands side by side (`.github/workflows/virtualmac1.yml`).

| Script | What it tells |
|---|---|
| `manifests.py LIST OUT` | which images or updates name a virtual Mac |
| `parts.py LIST BUILD...` | the start-up parts for virtual Macs, and where two device trees differ |
| `kernels.py BUILD` | the kernels on the system disk |
| `look.py BUILD` | drivers and framework files for VMs, and their processors |
| `pieces.py BUILD` | which drivers of the first VM collection a build has |
| `fits.py BUILD` | the calls out of the VM that our loader changes |
| `vz.py`, `helper.py` | what each half of Virtualization.framework knows |
| `firmware.py BUILD [FILE...]` | firmware files for PCs on a system disk, their drivers and words |
| `intel.py BUILD` | what only the Intel half of Virtualization.framework has |
| `vzcode.py BUILD helper\|framework ARCH WORD...` | which function uses a text, who calls it, what stands before a check; a function whole, by address or by Objective-C name |
| `boot.py BUILD` | the boot ROMs for VMs side by side: instructions, texts, certificates |
| `phones.py LIST BUILD:PRODUCT...` | names of VMs in images for iPhone, iPad, Apple TV and Vision Pro |
| `aea.py`, `cryptexes.py`, `tree.py` | encrypted system disks of macOS 15 on, and the separate system part since macOS 13 |
| `names.py BUILD` | names of virtual Macs in programs and settings |
| `apfs.py`, `lzvn.c` | the reader: disk image, APFS, compressed files, shared cache |
| `join.c`, `same.py BUILD` | our linker for a kernel and its drivers, and its result beside Apple's own of the same files |
| `kexts.py`, `who.py`, `around.py` | drivers with their descriptions; who has a name; what a driver does around a text |
| `own_tree.c`, `place11.c`, `loader.py BUILD` | a device tree of our own, and the boot test's loader with it, without a start |
| `fetch11.m`, `udif.c`, `drivers-11.3.txt` | the program for the Mac: fetches 11.3's parts from Apple and joins them there |
| `pieces-11.patch`, `loader-11.patch` | what macOS 11 needs in the boot test's reader and loader |

`image.py` and `images.py` come from the versions work (`compat/arm64`).
