# Licences, file by file

Our code is Apache-2.0. [REUSE.toml](../REUSE.toml) lists the files that aren't, one by one, because they hold code of others, and says where each comes from. `vmm/ci/check.sh` looks after the list on Linux with every
push. What helped us without being in our files is in [credits.md](credits.md).

## The rules

- **A new file is Apache-2.0**, in every folder, also between adapted ones. It needs no line anywhere.
- **Code of others keeps its licence**, also when it moves to a new file. Such a file keeps the notice of its authors and gets a line in REUSE.toml, with its source.
- **Change adapted files as little as possible.** New functions go into a file of our own, which the adapted one calls.
- **No GPL or LGPL code** in anything that we ship. Reading it is fine.
- Not Apple's code either, except in patches for its open kernel, which are APSL-2.0 and stay out of the installer.

The check reports a file that isn't in the list but holds somebody else's notice, changes another project's files, or shares ten or more long lines with an adapted file; and a listed one that has lost its notice or names no source.

## What isn't Apache-2.0

| Files | Licence | From | In the installer |
|---|---|---|---|
| 130 in `vmm/hv/src` | BSD-2-Clause; 9 headers BSD-3-Clause, the network card also ISC, `md5c.c` and `md5.h` RSA's own | HyperKit, so xhyve and bhyve | yes |
| 6 in `vmm/hv/src` (`pci_e82545.c`, `pci_fbuf.c`, `pci_virtio_console.c`, `e1000_defines.h`, `e1000_regs.h`, `mii.h`) | BSD-2-Clause; the two e1000 headers BSD-3-Clause | bhyve and FreeBSD's drivers | yes |
| `vmm/hv/linux/kvm.c`, two functions of it | BSD-2-Clause | HyperKit's `vmx_msr.c` | no |
| 3 in `arm64-boot-test/pci` | BSD-2-Clause | HyperKit | with Apple silicon |
| 3 in `vmm/firmware/UvmPkg`: the reset vector and the two lists of parts | BSD-2-Clause-Patent | EDK II | no |
| 4 patches in `vmm/firmware/patches` | BSD-2-Clause-Patent | EDK II | no |
| 2 patches in `vmm/opencore/patches` | BSD-3-Clause | OpenCore | no |
| 19 patches in `vmm/kernel` | APSL-2.0 | Apple's XNU | no |
| `vmm/firmware/test/qemu/uvm-bhyve.c`, `exits.c` | GPL-2.0-or-later | ours, but compiled into QEMU for tests | no |

None of these conflicts with Apache-2.0 for the rest: BSD, ISC and RSA's licence only ask for their notices; the APSL covers its own files and leaves others alone; and nothing under the GPL is linked with our code or shipped.

`vmm/kernel/linux/open/corecrypto` is our own work, written from the published standards and from what XNU's open source calls. Apple's headers of the same names, whose licence doesn't allow passing them on,
were at hand while they were written, for names and sizes. On 25 December 2026 we compared our files, `uvm_crypto.c` and those for older releases included, with Apple's by their words, by their order and by the form of
the code without its names. No comment is taken from Apple's. What is the same is what XNU's own source needs: names, prototypes, numbers, the fields that it reads (the GCM context's are named in sources under the
APSL, `osfmk/corecrypto/ccmode/src/ccmode_internal.h` of 10.13), and one-line calls that only pass their arguments on. What went further was written anew: the contexts of ChaCha20-Poly1305, which now only have the
size of Apple's, the start and the feeding of a hash, and the rounds of SHA-2. Results are the same in 80,000 random cases.

## How much of the adapted files is ours

Lines against HyperKit at 3cb0d547, on the VM monitor's branch, 25 December 2026. Again with `vmm/ci/check/licences.py --ours .`

| File in `vmm/hv/src` | Lines | Added | Taken away | Worth a file of our own? |
|---|---|---|---|---|
| `lib/pci_virtio_sock.c` | 1813 | 1174 | 1849 | Mostly ours, but spread over the whole file: only a new one, written from the virtio specification, would be ours alone. Worth it once somebody works on it anyway |
| `lib/vmm/vmm_instruction_emul.c` | 2627 | 637 | 398 | **Yes, about 360 lines:** `emulate_ssemov`, `alu`, `write_reg_operand`, `emulate_unary`, `emulate_exchange`, `emulate_cmpxchg`, `emulate_bittest` |
| `lib/vmm/intel/vmx.c` | 3128 | 377 | 56 | **Yes, about 200 lines:** the notes and dumps (`uvm_note_*`, `uvm_hist`, `uvm_dump_vcpus`) |
| `hyperkit.c` | 1368 | 300 | 11 | **Yes, about 140 lines:** `uvm_dump_all`, `uvm_power_off`, `guests_fault`, `show_stack`, `create_aps` |
| `lib/virtio.c` | 982 | 239 | 31 | **Yes, about 160 lines:** `vq_endchains*`, `vq_iov_*`, `vi_config_at`, `vi_log`, `vi_report` |
| `lib/pci_emul.c` | 2323 | 215 | 23 | **Yes, about 100 lines:** `evict_always_decoded`, `retry_bars`, `pci_cfgmem` |
| `lib/pci_ahci.c` | 2552 | 175 | 49 | Only `uvm_ahci_dump` (30 lines) |
| `lib/pci_virtio_net_vmnet.c` | 1004 | 174 | 66 | Only `vmn_start`, `vmn_wait`, `vmn_stop_all` (44 lines); `net_vmnet.c` is ours already |
| `lib/block_if.c` | 1213 | 154 | 76 | **Yes, about 70 lines:** `blockif_quiesce_all`, `blockif_listed`, `blockif_read_now` |
| `lib/acpitbl.c` | 1255 | 143 | 13 | **Yes, about 110 lines:** `pkglength`, `acpitbl_routes`, `acpitbl_build_ssdt` |
| `lib/vmm/io/vlapic.c` | 1778 | 100 | 29 | Only the TSC deadline timer (35 lines) |
| `lib/vmm/vmm_callout.c` | 359 | 81 | 103 | No, small changes in many places |
| `include/xhyve/virtio.h` | 536 | 69 | 6 | No, small changes in many places |
| `lib/vmm/x86.c` | 543 | 68 | 3 | No, small changes in many places |
| `lib/pci_virtio_block.c` | 534 | 60 | 20 | No, small changes in many places |
| `lib/pci_virtio_net_tap.c` | 805 | 50 | 19 | No, small changes in many places |
| `lib/vmm/vmm.c` | 2024 | 44 | 12 | No, small changes in many places |
| `lib/vmm/io/vrtc.c` | 1144 | 43 | 20 | No, small changes in many places |
| `lib/mevent.c` | 463 | 39 | 24 | No, small changes in many places |
| `lib/vmm/io/vioapic.c` | 516 | 39 | 2 | No, small changes in many places |
| `lib/vmm/vmm_mem.c` | 111 | 38 | 6 | No, small changes in many places |

31 more files have fewer than 38 lines of ours each, 243 together, and the other 78 none. In all, 4,462 lines were added and 2,935 taken away.

Moving the marked functions would turn about 1,200 of these lines into Apache-2.0. All of them were written by us, so moving them is allowed; what stays behind keeps its licence.
FreeBSD's six files came in already adapted to HyperKit, so there is no count for them; since then `pci_fbuf.c` got 55 lines and `pci_virtio_console.c` one.
