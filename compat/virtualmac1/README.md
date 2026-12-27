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
| `names.py BUILD` | names of virtual Macs in programs and settings |
| `apfs.py`, `lzvn.c` | the reader: disk image, APFS, compressed files, shared cache |

`image.py` and `images.py` come from the versions work (`compat/arm64`).
