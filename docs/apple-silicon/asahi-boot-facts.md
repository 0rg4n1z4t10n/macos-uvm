# What the rest of Asahi Linux, and close relatives, teaches us about booting macOS fast

Read 2026-12-24. **[V]** = read in the cited source, through WebFetch (a model's extract with short quotes, sometimes a stored copy or only the
first 100,000 characters). Re-read exact lines before coding. **[I]** = inferred. Nothing here was run on a Mac.
XNU = https://raw.githubusercontent.com/apple-oss-distributions/xnu/xnu-12377.121.6/ (macOS 26.5). Our kernel is xnu-13432.61.2 (27.3.1), no source.

## 0. Headlines
1. **[V] `/chosen/nvram-raw` is mandatory for a V3 store and our loader doesn't set it.** Without it the V3 handler returns null and the kernel panics
   "IONVRAMV3Handler creation failed". Details in 1. Unknown whether Apple's 27.3.1 template already carries it.
2. **[V] Apple's launchd has a boot mode that does almost nothing, and we already select it.** With `osenvironment` = `upgrade` and `-restore`, launchd on a
   VMA2 guest ran two dozen boot-task lines and reached its first spawn **11.7 ms** after its first line (section 5).
3. **[V] iBoot doesn't only set `osenvironment`; it has overlays in the device tree.** The VMA2 template's `/osenvironments` lists, per environment, properties for
   `/chosen` (ephemeral storage, trust-cache rules, boot-arg filter, SEP). Our loader deletes the node and applies none of them.
4. **Asahi publishes no macOS boot timing [V for the pages read].** The hypervisor page only says SPTM emulation is slower; the August 2021 report has no figures.
   KVM-on-Asahi projects give totals only (13-27 s to SSH, stock guests).

## 1. NVRAM V3, compared with `set_nvram()`
Sources: XNU `iokit/Kernel/IONVRAMV3Handler.cpp`, `iokit/Kernel/IONVRAM.cpp`; Asahi `apple-nvram/src/v3.rs`
(https://raw.githubusercontent.com/AsahiLinux/asahi-nvram/master/apple-nvram/src/v3.rs, repository licence **MIT**).

Store header, 24 bytes, little-endian, packed [V, both sources agree]:

| Offset | Field | Asahi's test sample | Ours | Checked by XNU |
|---|---|---|---|---|
| 0 | name u32 `'NVV3'` = bytes `33 56 56 4E` "3VVN" | same | same | yes |
| 4 | size u32 | 0x10000 | 0x10000 | must equal image length, which must equal `nvram-bank-size` |
| 8 | generation u32 | 1 | 1 | highest wins |
| 12 | state u8 | 0xFE | 0xFE | never compared |
| 13 | flags u8 | **0x5A** | **0x00** | no check seen |
| 14 | version u8 | 1 | 1 | must be 1 |
| 15 | reserved u8 | 0 | 0 | no |
| 16 | system_size u32 | 0x4000 | 0x4000 | nonzero publishes the "options-system" service |
| 20 | common_size u32 | 0xC000 | 0xC000 | **includes the 24-byte header**; below 24 underflows |

- **Our header is right.** Only `flags` differs from the sample. System + common = 0x10000 is correct because common contains the header [V].
- Free space must be 0xFF to the end of the bank; ours is [V].

Variable: 36-byte header, then name with NUL, then data, no padding [V]:
`u16 startId=0x55AA, u8 state, u8 reserved, u32 attributes, u32 nameSize (with NUL), u32 dataSize, u8 guid[16], u32 crc`
- States: 0x7F added; 0xFE in deleted transition; 0xFD deleted; 0xFB inactive. XNU loads only 0x7F.
- CRC = CRC-32 over the data bytes only. XNU skips a variable with a bad CRC; Asahi's parser rejects the whole bank.
- GUIDs in byte order: common `7C436110-AB2A-4BBB-A880-FE41995C9F82`, system `40A0DDD2-77F8-4392-B4A3-1E7304206516`.

Properties in `/chosen` [V]:
- Needed by the base handler: `nvram-bank-size`, `nvram-bank-count`, `nvram-current-bank`. Zero bank size panics "NVRAM size is 0 bytes...". Image: `nvram-proxy-data`.
- **Needed by V3: `nvram-raw`** (first 4 bytes read as u32). Missing: "No nvram-raw entry", null handler, panic, **no fallback to the old format**.
  The same check is in xnu-11417.121.6. Value: true = append in place (`syncRaw`), false = rewrite a bank (`syncBlock`). With no NVRAM controller both return at once.
- `nvram-total-size` isn't read in the two files. RELEASE kernels delete `nvram-proxy-data` after parsing.
- An older VMA2 template (https://gist.github.com/blacktop/c480ec1eeb87767e714e054f78128c42) shows only `nvram-total-size`. Ambrosia's `tree.rs` sets no `nvram-raw` and boots
  27.2.1, so either newer templates carry it or 27 dropped the check [I].
- The VMA2 aux disk holds two banks of 512 KiB (Ambrosia docs/boot-process.md) [V]. 64 KB is fine: nothing checks an absolute size [I].
- `/options` must exist in the tree, or `IOPlatformExpert.cpp` hits an assert in `processTopLevel` [V].
- Only variable worth writing: `com.apple.System.rtc-offset` (Ambrosia uses `0x1`), and only if `avp-rtc` is kept and `timed` runs [V].

## 2. Boot arguments that matter
| Argument | Effect | Source |
|---|---|---|
| `rd=md0` | RAM disk root; skips the media wait **and** the root-seal check (`!bsd_rooted_ramdisk()`) | XNU IOKitBSDInit.cpp, bsd_init.c [V] |
| **`-restore`** | adds `CSR_ALLOW_UNRESTRICTED_FS`; Apple's own VMA2 RAM disk boot uses it. Keystore printed "load skipped in restore mode" there | kern_csr.c; nick-botticelli log (section 5) [V]. That `-restore` rather than `osenvironment` causes the skip is [I] |
| `-progress` / `-noprogress` | Apple uses `-progress` in restore; keep ours, we have no screen | same log; our notes |
| `-nobsdmgroot` | no pivot to BaseSystem; `-s`, or a root outside a volume group, also stops it | bsd_init.c [V] |
| `wdt=-1` | root wait never falls back to recovery: **a missing root then loops forever**. Good for debugging, wrong for a product with a real disk | IOKitBSDInit.cpp [V], advice [I] |
| `nvram-log=1` | NVRAM logging, used by worthdoingbadly.com/xnuqemu3 | [V that it's used], effect [I] |
| `iocthreads=N` | overrides the number of IOKit matching threads | IOService.cpp [V]; speed effect unknown |
| `keepsyms=1` | keeps `__LINKEDIT` | OSKext.cpp [V]; cost unknown, drop it in the timed run [I] |
| `epdm-skip-nvram` | only with `ephemeral-data-mode` | IONVRAM.cpp [V] |
| `debug=0x14e serial=3 apcie=0xfffffffe -enable-kprintf-spam wdt=-1 clpc=0` | Asahi's line for macOS under m1n1: debugging and real hardware, nothing for speed | https://asahilinux.org/docs/sw/m1n1-hypervisor/ [V]; judgement [I] |
| `cs_enforcement_disable=1 amfi_get_out_of_my_way=1 io=0xfff kextlog=0xffff` | emulator bring-up; the logging ones slow boot | xnuqemu3 [V]; judgement [I] |

- **Filter:** the template's `allowed-boot-args` is `trace,trace_wake,kperf,-x` (recoveryOS: `rp0`) [V]. The filter is iBoot's, controlled by policy key `sip3`
  (https://asahilinux.org/docs/fw/boot/ [V]), so it doesn't apply to us [I].
- `-x` isn't parsed on ARM in OSKext.cpp [V].

## 3. What a RAM disk or recovery boot needs
**Restore RAM disk (what we do)**
- [V] Apple's order, from https://gist.github.com/nick-botticelli/5398b9c3dd7dc2b9101f6037f585f72f and .../864032b0ece1765f813ffcf12a047c48 (macOS 12, xnu-8019.41.5 VMAPPLE):
  "external trust cache module 0 with 422 entries", AMFI, Sandbox, AppleVPKeyStore skipped, `md0` added, "BSD root: md0", HFS mount of `arm64eCustomerRamDisk`, launchd.
- [V] Device tree entry `/chosen/memory-map` `RAMDisk`. No root hash: `system-volume-auth-blob` was missing in that boot and it continued.
- [V] Trust cache: static block below the kernel collection. BaseSystem has its own (`BaseSystemTrustCache.img4`), and its own root hash (`base_system_root_hash.img4`).
- [V] Ambrosia's restore set: `boot-command`=7, `boot-type`="remote", `osenvironment`="upgrade", `security-downgradable`=1, `root-snapshot-name` from the manifest hash. We match except the last.
  It also sets `/chosen/handoff` `boot_type`=7 and `/product` `allow-hactivation`=1, which we don't.

**`osenvironment` consumers [V]:** `kern_csr.c` compares `recoveryos` and `darwinos-ramdisk` (unrestricted FS; recovery also allows device configuration).
`kern_mib.c` exports it as `hw.osenvironment`; launchd logs "boot-mode set by sysctl: upgrade".

**Overlays in the template's `/osenvironments` [V, blacktop gist]; that iBoot merges them into `/chosen` is [I]:**

| Environment | Properties |
|---|---|
| upgrade | `amfi-exec-req-tc`=1, `enable-sep-rm`=1, empty `allowed-boot-args` |
| recovery | `ephemeral-storage`=1, `amfi-allows-trust-cache-load`=1, `use-recovery-securityd`=1, `protected-data-access` and `sepfw-load-at-boot` off |
| recoveryos | `csr-allow-device-configuration`=1, `amfi-exec-req-tc-overrideable`=1 |
| darwinos-ramdisk | `ephemeral-storage`=1, `protected-data-access` and `sepfw-load-at-boot` off |

- [I] `amfi-exec-req-tc` looks like "only run programs in a trust cache". Leaving it out, as now, is the easier setting for our own binary.
- [V] `/filesystems` has `fstab-ephemeral-recovery-data`: `/private/var` as a RAM file system, `size=262144,template=/private/var/`. A ready-made writable `/var` for a RAM disk root [I].

**Recovery as root later**
- [V] Kernel, device tree, root hash and trust cache sit in Preboot/Recovery under `boot/<hash>/`; the image is `usr/standalone/firmware/arm64eBaseSystem.dmg`, a disk image with a GPT and one APFS volume.
  "When RecoveryOS loads, this partition is copied to tmpfs, and the DMG is attached from there" (https://asahilinux.org/docs/platform/stock-partition-layout/).
- [V] `bsd/kern/imageboot.c`: `rp0`, `arp0`, `rp`, `root-dmg`, `auth-root-dmg` name an image by `file://`; `-rootdmg-ramdisk` and `-bsdmgroot-ramdisk` load it into memory. imageboot switches off `require_rootauth` in bsd_init.
- [I] For us: hand the BaseSystem image over as `md0` instead; no copy inside the guest. Whether the kernel roots from a GPT-wrapped image on `md0` is untested; giving it the bare APFS container avoids the question.

**Reading the IPSW (Asahi installer, MIT, `src/stub.py`, `asahi_firmware/img4.py`) [V]:** opens the IPSW over HTTP ranges; picks the `BuildIdentities` entry by `ApBoardID`, `ApChipID`, `Info.DeviceClass`,
`Info.RestoreBehavior`="Erase", `Info.Variant`="macOS Customer"; skips `BaseSystem`, `OS`, `RestoreRamDisk`, `RestoreTrustCache`, `Cryptex*`. BaseSystem may be `aea`-encrypted; the key comes from the file's header.
For recovery we'd want exactly those skipped `BaseSystem` entries. IM4P: LZFSE only, same as our `im4p_payload()`.

## 4. What waits or polls when something is missing
| Missing | Result | Source |
|---|---|---|
| `IORTC` | 30 s wait | IOStartIOKit.cpp [V] |
| Interrupt controller named by a node | **waits forever** (`lookUpInterruptController`, `setCPUInterruptProperties`) | IOPlatformExpert.cpp [V] |
| Root device | 60 s passes, 5 s sleep per mount retry; not with `rd=md0` | IOKitBSDInit.cpp [V] |
| `unique-chip-id` (8 bytes) or `chip-id` (4) | no platform UUID; `gethostuuid` callers block | IOPlatformExpert.cpp; KidoDarwin loader/src/devtree.c [V]. We set both |
| AES engine | macOS 26 hangs mounting root | Ambrosia docs/machine.md; aquarat docs/NOTES.md [V]. Not for a RAM disk [I] |
| `avp-sealed-registers` node | 27.0.1 never answers SSH; device itself never touched | machine.md [V] |
| Address 0x004ffff8 | dropped by HVF, panic under emulation | machine.md [V] |
| SEP | no wait seen in the VM: the kernel has `AppleVPKeyStore`, and the restore tool logged "device has no sep" | nick-botticelli log [V] |
| Network control queue completion | configd stops, about 1 boot in 12 (17 of 203); 0 of 200 with the ring fix | aquarat docs/PERFORMANCE.md [V] |
| Sound reply | `AppleVirtIOSound` sleeps with no timeout | NOTES.md [V]: leave sound out |
| Display | restore tool waits about 10 s for `IOAVController` (between 09:57.68 and 10:07.73), in userland | nick-botticelli log [V]: don't run Apple's restore tool in timed boots [I] |
| kernelmanagerd | registry held busy until it reports in (`adjustBusy(1)`) | IOStartIOKit.cpp [V]. **[I] With almost no launchd jobs, any program that waits for a quiet IOKit will wait out its timeout** |
| `/product` `sub-product-type`, `unique-model` | apsd aborts; loginwindow waited about 100 s | xnulinux docs/production.md [V] |

- `--minimal-tree` removes every `/arm-io` node that has `compatible` and `reg`, except uart, rtc and gic. If a kept node points to a removed controller, expect the second row [I]. That probably includes `avp-sealed-registers`: fine for a RAM disk, keep it for full macOS [I].
- XNU's boot also prints "dlil_init: Waiting for all the create dlil kernel threads" [V]; no duration known.

## 5. How long stages take
- **[V] launchd in restore mode, VMA2 guest, macOS 12, wall clock in the log:** first line 01:09:57.102340, "Early boot complete" .113184, first spawn (syslogd) .114065 = **11.7 ms**. Skipped: fsck, both mount phases,
  data-protection, fips, cache-start, rc.server and others. Of the 11.7 ms, 8.0 is `restore-datapartition`, "optional boot task not present". Jobs then sit in "on-demand-only mode".
- [V] `pmap_startup()` in VMA2: 3.7 ms and 3.0 ms (two logs; the first had about 3.7 GB of free memory, the second not read). Memory setup is not a target at 4 GB [I].
- [V] corecrypto self-tests exist in the arm64 kernel: 1,587 ms in total under full QEMU emulation of iOS-type hardware in 2020 (PBKDF 584, RSA 349, ECDSA 205, integrity 139). https://gist.github.com/zhuowei/5aa668e76f387374cd56848313aa2197
  [I] Tens of ms or less on a real core; ours will be inflated the same way in the QEMU rig. No boot argument to skip them was found in a source.
- [V] Real M4 Pro, macOS 26.2: kernel start 5.30 s after power, SEP keystore +0.40, APFS module +0.83, launchd +1.08 s; launchd to OpenDirectory another 3.5 s (eclecticlight.co, 2026-02-03). A VM without SEP should beat 1.08 s [I].
- [V] Virtualization.framework guest: about 28.0 s of kernel uptime at launchd in the restore log. It includes firmware, USB transfer and full serial logging, so **not** a kernel time [I].
- [V] KVM on Asahi, stock guests, to SSH: 21.7 s (27.0.1), 27.4 s (27.2.1) steelbrain; 13-24 s aquarat (about 17 s without GPU); about 25 s omvm.
- [V] In xnulinux: loginwindow +3 s, Dock +49 s in the native VM with 2 CPUs.

## 6. muvm, libkrun
- [V] libkrunfw ships the kernel as a shared library; the linker maps it and libkrun can "directly inject those mappings into the guest without any kind of additional work nor processing". Kernel and patches GPL-2.0-only, library LGPL-2.1-only; libkrun Apache-2.0.
- **[I] Best idea here for us:** save the unpacked, already patched kernel collection and RAM disk as page-aligned files and map them copy-on-write into guest memory, instead of unpacking and `memcpy` per boot (now 82 MB + 324 MB).
  The slide still varies per boot because it only depends on where we map it. Kernel pages it writes (fixups) are copied on touch, so measure it.
- [V] muvm pins its threads to the performance cores and takes the vCPU count from that list; memory is supplied on demand. [I] macOS has no pinning: use the highest QoS for vCPU threads.
- muvm has no start-time figures. Its licence was not read.

## 7. Licences
| Code | Licence | Reuse |
|---|---|---|
| asahi-nvram | MIT | yes, with notice |
| asahi-installer (`img4.py`, `stub.py`) | MIT | yes, with notice |
| libkrun | Apache-2.0 | yes, with notice |
| libkrunfw | GPL-2.0-only / LGPL-2.1-only | idea only |
| Ambrosia | GPL-2.0+ or LGPL-3.0+ | facts only |
| aquarat, omvm | GPL-2.0+; steelbrain's parts unlicensed | facts only |
| XNU | APSL 2.0 | facts only |

## Not read
github.com/vintoware/omvm page (rate limit twice; its raw README was read), AsahiLinux/docs file listing (refused by robots rules), muvm's licence file, the rest of IOService.cpp and of the logs past 100,000 characters.
m1n1's own loading code is another agent's topic.

## Open questions only a test on a Mac can answer
1. Does the 27.3.1 template contain `nvram-raw`? (`uvm-boot-test tree`, no hypervisor needed.) Does the kernel get past NVRAM without it?
2. Kernel entry to launchd with `-restore` against without; does AppleVPKeyStore still say "load skipped"?
3. Is launchd's 11.7 ms still true on 27.3.1? Does `restore-datapartition` still cost 8 ms?
4. Will launchd in upgrade mode start our own job instead of Apple's restore tool, and does Xcode's toolchain mind that mode?
5. Self-test time on an M5 core. Does `iocthreads` change matching time?
6. Does mapping a prepared kernel file copy-on-write beat `memcpy`?

## What this means for boot time
- Kernel to launchd has no known fixed cost above tens of ms in a VM, apart from waits we cause ourselves [I]. The first run should look for the 30 s clock wait and forever-waits, not for slow code.
- launchd isn't inherently slow: stock boot tasks take seconds, upgrade mode took 12 ms. So keep Apple's launchd in upgrade mode with our job in it before replacing process 1 [I].
- Host side: map prepared files instead of copying about 400 MB.

## What should change in our loader
1. `set_nvram()`: add `dt_set32(chosen, "nvram-raw", 0);`. Header stays; set the flags byte to 0x5A to match the sample (`0x00015afe`), optional.
2. `BASE_ARGS`: add `-restore`; drop `keepsyms=1` from timed runs; `wdt=-1` only while debugging.
3. Read the chosen `/osenvironments` overlay before deleting the node, print it, and apply its harmless parts (`enable-sep-rm`; `ephemeral-storage` for a recovery root). Leave `amfi-exec-req-tc` out until our binary is in the trust cache.
4. Check that `/options` exists after filling the tree, and that every `interrupt-parent` still points to a node, above all with `--minimal-tree`.
5. For full macOS later: keep `avp-sealed-registers`, provide AES, a virtio network without a control queue, no sound.
6. Later: map a prepared kernel and RAM disk instead of `memcpy`.
