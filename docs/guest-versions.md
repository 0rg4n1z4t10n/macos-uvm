# macOS guest versions

Which macOS versions can run as guests of `uvm`, how far each one gets today, and what stops the others.
Everything marked **tested** ran on GitHub's `macos-15-intel` runner through `.github/workflows/compat.yml`; the run is
linked. **Read** means that a source says so and nobody here tried it. **Inferred** is our own conclusion.

## The plan: every production release

The goal, set on 2026-12-24: all public production builds of macOS start and run as they should in our microVM, from the oldest
that is feasible to the newest. For now the oldest and the newest build of each major release stand for the rest. PowerPC is left out.

**Supported from: 10.9.** 10.8 is tried right after it, because the same work covers it. 10.7 stays on the way through firmware (menu
reached, below), as its clock needs work of its own. 10.4 to 10.6 can't be had from Apple as complete systems.

**State:** every build in "Results of the fast start" below starts and runs with today's fast start (`direct-boot.sh`): 10.8.5 to 26.7.5.
What else is said of the versions here is read or inferred unless it says tested.

### The builds, and what Apple still offers

Asked on 2026-12-24, by header only: `compat/ci/offers.py` and `inventory.py`
([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51624594989)). Every address is in `compat/releases.json`. Build numbers and dates
come from Wikipedia and The Apple Wiki, and from Apple's own list for 2024 on. Test builds (betas) are left out.

| Major | Processors | Oldest build | Can it be had? | Newest build | Can it be had? |
|---|---|---|---|---|---|
| 27 | Apple silicon | 27.0, 26A428, 2026-09-14 | installer, restore image | 27.3.1, 26C91, 2026-12-21 | installer, restore image |
| 26 | both | 26.0, 25A354, 2025-09-15 | **whole update, at Apple (4)** | 26.7.5, 25G450, 2026-12-21 | installer |
| 15 | both | 15.0, 24A335, 2024-09-16 | **whole update, at Apple (4)** | 15.8.5, 24H350, 2026-12-21 | installer |
| 14 | both | 14.0, 23A344, 2023-09-26 | **whole update, at Apple (4)**, or its restore image (2) | 14.8.10, 23J643, 2026-12-21 | installer |
| 13 | both | 13.0, 22A380, 2022-10-24 | **whole update, at Apple (4)**, or its restore image (2) | 13.7.8, 22H730, 2025-08-20 | installer |
| 12 | both | 12.0.1, 21A559, 2021-10-25 | **whole update, at Apple (4)**, or its restore image (2) | 12.7.6, 21H1320, 2024-07-29 | installer |
| 11 | both | 11.0.1, 20B29, 2020-11-12 | **whole update, at Apple (4)**, or its restore image (2) | 11.7.11, 20G1443, 2026-02-02 | installer |
| 10.15 | Intel | 10.15, 19A583, 2019-10-07 | no (5); oldest offered 10.15.3 (19D2064) | 10.15.8, 19H2036, 2026-02-02 | 10.15.7 installer (19H15) and the 2022-005 update; no address found for 10.15.8 |
| 10.14 | Intel | 10.14, 18A391, 2018-09-24 | no (5); oldest offered 10.14.4 (18E2034) | 10.14.6 with 2021-005, 18G9323, 2021-07-21 | installer (18G103) and the update |
| 10.13 | Intel | 10.13, 17A365, 2017-09-25 | no (6); oldest offered 10.13.4 (17E199) | 10.13.6 with 2020-006, 17G14042, 2020-11-12 | installer (17G66) and the update |
| 10.12 | Intel | 10.12, 16A323, 2016-09-20 | no (3, 7); oldest offered 10.12.6 | 10.12.6 with 2019-005, 16G2136, 2019-09-26 | installer (16G29) and the update |
| 10.11 | Intel | 10.11, 15A284, 2015-09-30 | no (3, 7); oldest offered 10.11.6 | 10.11.6 with 2018-004, 15G22010, 2018-07-09 | installer (15G31) and the update |
| 10.10 | Intel | 10.10, 14A389, 2014-10-16 | no (7); oldest offered 10.10.5 | 10.10.5 with 2017-003, 14F2511, 2017-07-19 | installer (14F27) and the update |
| 10.9 | Intel | 10.9, 13A603, 2013-10-22 | no (7); oldest offered 10.9.5 | 10.9.5 with 2016-004, 13F1911, 2016-07-18 | recovery system (13F34) and the update; no installer |
| 10.8 | Intel | 10.8, 12A269, 2012-07-25 | no; oldest offered 10.8.5 | 10.8.5 with 2015-006, 12F2560, 2015-08-13 | installer (12F45) and the update |
| 10.7 | Intel | 10.7, 11A511, 2011-07-20 | no; oldest offered 10.7.5 | 10.7.5 with 2014-004, 11G1120, 2014-09-17 | installer (11G63) and the update |
| 10.6 | Intel | 10.6, 10A432, 2009-08-28 | no | 10.6.8 with 2013-004, 10K1136, 2013-09-12 | updates only |
| 10.5 | Intel, PowerPC | 10.5, 9A581, 2007-10-26 | no | 10.5.8 with 2012-003, build unknown, 2012-05-14 | 10.5.8 update only (9L30) |
| 10.4 | Intel, PowerPC | 10.4.4, 8G1165, 2006-01-10 | no | 10.4.11 with 2009-005, 8S2525, 2009-09-10 | 10.4.11 update only (8S2167) |

"No" means that the build has to come from somebody who still has its installer. Builds that came only on certain new Macs are left out, such as 11.0 (20A2411).

1. From 15 on the disk images in a restore image are encrypted (`.dmg.aea`). Whether Apple's own `aea` tool opens them for us hasn't been tried.
2. **The restore images are made for Apple silicon, but the whole Intel system is in them**, because macOS has one system volume for both. Read in
   11.0.1's and 13.0's ([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51624594989)): the Intel kernel collection, programs
   for both processors, and in 11.0.1 the Intel library cache. 12.0.1 and 14.0 are built the same way by their list of contents (inferred). It is the only way
   left at Apple to the first Intel builds of 11 to 14, since their installers are gone from its servers.
3. The App Store's packages of these two still answer, but they are encrypted and of no use.
4. **Apple still serves the whole update of these builds**, and of the newest ones ([list](recovery-versions.md)), though the installers of the first ones are gone: a zip of 11 to 17 GB, the same one that the installer carries inside. The addresses are in the lists of
   [The Apple Wiki](https://theapplewiki.com/wiki/OTA_Updates/Mac), one page for each version from 11.0.1 on, in the rows without a prerequisite. `compat/ci/base-from-zip.py` reads only the Intel
   recovery system out of it, in under a minute, and checks Apple's signature on its chunk list and every chunk ([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51737036693): all six, 11.0.1 to 26.0). So the Wayback Machine isn't needed.
   From 12.0.1 on that recovery system isn't a disk image in the zip but a "patch" to nothing, `basesystem_patches/x86_64BaseSystem.dmg`: 60 bytes of header, then the image in pbzx.
5. Apple's address is known and answers 403, and the Wayback Machine hasn't kept the files.
6. Not even an address is known.
7. It was only ever in the App Store, encrypted for each buyer.

For Intel, Apple offers something complete of every major release from 10.7 on. For Apple silicon it offers the oldest and
the newest restore image of 11 to 27, though the last ones made for older releases are 11.6, 12.6.1, 13.6, 14.6.1, 15.6.1 and 26.6.2.

### First builds: who still has them

**For 11.0.1 to 26.0 this is settled another way:** Apple still serves their whole updates (note 4 above). What follows is how the installers were looked for.

Asked on 2026-12-24, starting from the [lists of full installers](https://mrmacintosh.com/how-to-download-macos-catalina-mojave-or-high-sierra-full-installers/) at mrmacintosh.com:
today's pages, 25 older copies of them in the Wayback Machine, Apple's update catalogs as the Wayback Machine copied them in 2018 to 2020, and its list of files under Apple's download hosts
(`compat/ci/sources.py`). Only Apple's addresses count, at Apple or as the Wayback Machine's copy of one.

| Build | Apple today | Wayback Machine | How it is checked |
|---|---|---|---|
| 26.0, 25A354 | installer gone (403 or 404) | **kept whole by its list**, 16.9 GB | not handed out so far: 25 tries, only server errors ([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51684044014)); needed, since Apple's restore image is encrypted |
| 15.0, 24A335 | installer gone (403 or 404) | **kept whole by its list**, 14.5 GB | not handed out so far: 25 tries, only server errors ([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51684044014)); needed, since Apple's restore image is encrypted |
| 14.0, 23A344 | installer gone (403 or 404) | **kept whole by its list**, 12.8 GB | not handed out: 25 tries, only server errors ([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51684044014)); not needed, Apple's restore image holds the system |
| 13.0, 22A380 | installer gone (403 or 404) | **kept whole by its list**, 12.2 GB | **whole and Apple's**: signature good up to Apple's root certificate, every byte read, all checksums good ([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51684044014)) |
| 12.0.1, 21A559 | installer gone (403 or 404) | **kept whole by its list**, 12.1 GB | not handed out: 25 tries, only server errors ([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51684044014)); not needed, Apple's restore image holds the system |
| 11.0.1, 20B29 | installer gone (403 or 404) | **kept whole by its list**, 12.2 GB | not handed out: 25 tries, only server errors ([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51684044014)); not needed, Apple's restore image holds the system |
| 10.15, 19A583 | gone (403): product 061-18881 of 2019-10-07 | not kept | |
| 10.14, 18A391 | gone (403): product 041-08708 | not kept | |
| 10.13, 17A365 | no address: the oldest catalog copy with installers is of April 2018 (10.13.4) | not kept | |
| 10.12, 16A323; 10.11, 15A284 | App Store packages, encrypted | nothing readable | |
| 10.10, 14A389; 10.9, 13A603 | nothing | nothing | |

- **A trap:** Apple still serves an installer that calls itself 10.14 (product 041-88755). It holds 18A384a, a test build from before the release. The same goes for 041-88788, 10.14.4's 18E194e.
- **For the five releases without a source** the test starts with the oldest build that Apple offers, until somebody brings the first one. What helps is an "Install macOS" or "Install OS X" app from that time, for example in an old backup.
  Its `InstallESD.dmg` can be checked on a Mac with `pkgutil --check-signature` on the packages in it, and `BaseSystem.dmg` against its chunk list.
- **Wayback Machine:** it answers most tries for files this large with an error (502 or 504), so `compat/ci/pkgcheck.py` keeps trying. Addresses are in `compat/firsts.txt`. An installer belongs in the folder of the machine that tests it,
  never in the repo, a release or a registry.

### What the fast start needs on each release

"File" was read in that release's own kernel by `compat/ci/fastpath-facts.sh`
([first run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51624054899), [10.13 to 10.15](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51625463396));
the builds were 26.6.2, 15.4.1, 14.6.1, 13.4.1, 12.5.1, 11.6 and the last recovery system of each older release. The rest was read in Apple's published source, first and last version of each.

| macOS | Kernel on disk (file) | Loader (`kcboot.c`) | Virtio drivers in it (file) | Network card | Commands | `netkey.py` |
|---|---|---|---|---|---|---|
| 26 | collection | as it is | disk, network, vsock | virtio | vsock | stops: only 32 unused bytes before the driver's code; patch 0007 uses those behind it |
| 15 | collection | as it is | the same | virtio | vsock | runs (15.8.3); fits 15.4.1 |
| 14 | collection | as it is | the same | virtio | vsock | fits 14.6.1 |
| 13 | collection | as it is | the same | virtio; the driver for the e1000 card is gone | vsock | not needed: no such check up to 13 |
| 12 | collection | as it is | the same | virtio or e1000 | vsock | not needed |
| 11 | collection | as it is | the same | virtio or e1000 | vsock | not needed |
| 10.15 | one packed file (LZVN) | **new way** | disk and network, no vsock | virtio or e1000 | TCP or serial | not needed |
| 10.14, 10.13 | the same | the same new way | none | e1000 | TCP or serial | not needed |
| 10.12 | the same | the same | disk only | e1000 | TCP or serial | not needed |
| 10.11, 10.10 | the same | the same | none | e1000 | TCP or serial | not needed |
| 10.9, 10.8 | packed with LZSS | the same | none | e1000 | TCP or serial | not needed |
| 10.7 | LZSS, with a 32-bit kernel beside it | the same, and the clock's rate by another route | none | e1000 | TCP or serial | not needed |

AHCI disks work on all of them (their driver is in every file), so `DISKDEV=ahci-hd` replaces virtio where its driver is missing.

**One new way to load the kernel covers 10.7 to 10.15.** Up to 10.15 the kernel and its drivers are one packed program and not a collection. The loader has to unpack it, accept
that kind of file and leave out the collection's address. Entry point, hand-over and device tree are the same in all versions, and fixed addresses need no
further work. With an HFS+ root, `media=UUID` works everywhere.

**Patches for `vmm/`**, in `compat/vmm-patches`, not merged. They go on top of `claude/project-thread-zzi2w0` at the commit in `compat/vmm-ref`.
All but 0019 to 0022 are merged there and no longer in the folder. What has run on a Mac is under "Results of the fast start".

| Patch | What it does | Why this way | Checked on Linux |
|---|---|---|---|
| 0003 | `kcboot.c` takes the kernels of 10.7 to 10.15; `vmm/tools/unpack-kernel.py` unpacks them, once for each base disk | The kernel moves its drivers itself, so placing the segments is enough. Unpacking at each start would cost time | the kernels of all nine land in memory as in their files, and every driver is where the kernel's list says |
| 0004 | No zeroing of zeros on 10.7 to 26, not only from 15.4 | Later 12 to 15.3 have other numbers for the same flag; older ones call a function, and that call goes | found exactly once in all 15; 1 byte changes, or the 5 of the call |
| 0005 | `uvm-init` names the network card on 11 and 12 | `host_get_io_master` is in every version, `host_get_io_main` only from 13 | builds; that name is in the public source of 10.7 to 26 |
| 0006 | The smaller step for page records on 11 to 13 | The same number stands near the same variable in a second function there, so the loader left both alone | now one place in each |
| 0007 | `netkey.py` on 26 | There is room behind the driver's code when there is none before it | 26.6.2's own collection: both checks accept our key |
| 0008 | `UVM_VMM_CPU_MODEL`: the processor model that the guest sees | One value serves every old kernel; the features stay the Mac's own | compiles only |
| 0009 | Everything else that 10.8 to 10.15 need: guest programs for old systems (`make old`), commands over a 1 MB AHCI disk that both sides read and write, a writable system volume with 1 GB free, and `direct-boot.sh` choosing all this by itself | No vsock below 11, and the serial card's driver isn't in the kernel file, while the AHCI driver is in all. TCP would need the network first and would open a root shell to it. No memory disks there, so each start gets its own copy of the disk | the disk line with its own tests, the free space with Apple's `fsck_hfs`; the guest programs only compile |
| 0010 | `uvmctl.py shutdown`: the agent halts the guest | `kill -TERM 1`, which the test sent first, is refused by the kernel for our process 1 | worked on a Mac with 26.7.5 and 15.8.5 |
| 0011 | Virtio devices without MSI-X find out from the driver's first access whether it looks for the device's own registers at 24 or at 20 | See "Interrupts" below. The VMM can't ask the guest for its version, and one offset breaks the other drivers. `UVM_VMM_VIRTIO_LOG=1` prints what a driver reads and writes | tests with made-up drivers of both kinds; on a Mac 14.8.10, 13.7.8 and 12.7.6 then found their disk and started |
| 0012 | `MSIX=1` for `direct-boot.sh`; `UVM_VMM_VIRTIO_MSI=0` leaves only the interrupt pin | The fast start offers plain MSI (`-W`) because it costs fewer exits. It was made to compare the ways: 14.8.10 takes MSI even when MSI-X is offered, so this wasn't what kept its network silent | compiles |
| 0013 | With `UVM_VMM_VIRTIO_LOG=1` the state of each device's queues at the end of a VM | Tells a guest that never sent from one that missed the interrupt | compiles |
| 0014 | The network card receives from `DRIVER_OK` on, not only from the driver's first notify; the agent tells the host that it is ready over a blocking connection with a time limit | Two reasons for one silence on 12.7.6 to 14.8.10. The queues' record (0013) shows Apple's older network driver with nine receive buffers and no notify for them, so our card dropped every frame. And up to macOS 14 a vsock `connect()` on a non-blocking socket returns "in progress" from inside the protocol, for which the kernel clears the socket's "connecting" state: the host's answer is then reset (`vsock_connect` and `vsock_put_message` in Apple's public source; mended in 15.0's) | a card test without notifies fails before and passes after; the agent's tests give the same as before |
| 0015 | `unpack-kernel.py` unpacks LZVN itself | On a Mac with macOS 26 Apple's library unpacks 10.14.6's kernel to other bytes than the open source `lzfse` does; the kernel's checksum shows it. One way everywhere also needs no extra tool on Linux | the same bytes as `lzfse` for 11,773 made-up blocks; Apple's kernels with `loader-check.sh` |
| 0016 | On 10.8 and 10.9 `uvm-init` names the first network card by its registry number; the agent halts the guest itself when `shutdown` hasn't after 20 s | The request to name all cards always fails there with "no memory": Apple's `OSSet::withSet(set)` compares with the capacity that it was given, 0, and gives up (public source, `libkern/c++/OSSet.cpp`; mended in 10.10). `shutdown` works through Apple's launchd, which isn't running | compiles for old and new systems |
| 0017 | `dns -v` says what it sent and got; `lookup` asks the DNS server over a plain, a bound and a connected socket | Our name service gets no answers on 10.14.6 and 14.8.10, though `res_query` does on the same system; this shows which kind of socket fails | on Linux all three answer |
| 0018 | `UVM_VMM_NET_LOG=1` prints a line for each IPv4 frame between guest and host: addresses, ports, length, whether the checksum holds | To see whether a question to the DNS server leaves the VM and whether its answer comes back, which neither side's programs tell | compiles for the Mac; the line itself tried on Linux |
| 0019 | `uvm-init` ends when the kernel is already halting, and process 1 asks for the halt itself in place of starting it again | Every version took about 14 s to shut down, and 10.9 more than 30: the kernel waits 3 s (30 s up to 10.10) for programs that catch SIGTERM. Ours caught it and called `reboot` too, which fails as a halt is under way and marks the program so that no signal reaches it any more, SIGKILL included: 10 s more (60 s up to 10.10; public source, `bsd/kern/kern_shutdown.c`, `kern_xxx.c`) | on Macs 10.14.6 shuts down in 3.2 s in place of 16, 14.8.10 in 1.3 in place of 14 |
| 0020 | `UVM_VMM_NOT_LOADED`: the kernel doesn't load the security extensions named there by itself; `direct-boot.sh` names the application firewall, `com.apple.nke.applicationfirewall`. Empty, or `UVM_VMM_SECURE=1`, loads it again | Up to macOS 14 this driver keeps back every UDP packet that comes in until Apple's firewall service has decided on the program, and our start has no such service: the DNS server's answers reached the guest (0018) and `netstat -s` counted all of them as "dropped due to full socket buffers". TCP and ping work. The driver of 15 and 26 lets them pass. Its key in the driver list gets another name of the same length, because a shorter list (`UVM_VMM_TRIM=1`) stops 10.14.6 at once | a made-up kernel and Apple's own (`loader-check.sh`); on Macs names answer on 10.9.5 to 14.8.10 |
| 0021 | The agent never writes more than 64 KB at once to a vsock | Of an 8 MB file 2 MB came out of 11.7.11, and the guest was told that all went out. `UVM_VMM_VSOCK_DEBUG=1` shows one packet of 65,536 bytes and three of 0 for each write of 256 KB: the kernel cuts a write into packets of 64 KB, and in macOS 11 only the first one has its length filled in. 12 and later do it for all. A guest's own programs that use vsock need the same care on 11 | the agent's tests on Linux; on a Mac all files come out of 11.7.11 whole |
| 0022 | `make old` builds without `_FORTIFY_SOURCE` | The network helper ended at once on 10.8.5: `strlcpy` had become `__strlcpy_chk`, which came with 10.9 | on a Mac 10.8.5 gets its address and reaches the web |

**Interrupts of virtio devices.** `compat/ci/driver-calls.sh BUILD` lists the functions of Apple's virtio driver and what each one calls, by name.
Between 14 and 15 Apple rewrote how the driver takes interrupts: 14.8.10 has one handler for all queues of a device, 15.8.5 gives each queue a handler and a vector of its own when there is more than one.
Seen in the register log: with plain MSI the drivers of 12 to 15.0 act as if they had MSI-X. They write vector numbers at 20 and 22 and look for the device's own registers at 24, where the
virtio standard puts them only with MSI-X. 15.8.5 and 26 look at 20, as the standard says.

`compat/ci/loader-check.sh VERSION` does the check: it builds the VMM's own loader as a Linux program, gives it Apple's kernel from the recovery system, and compares
guest memory, registers and hand-over with the file. Nothing of Apple's runs or is kept ([all 15](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51631341510); [10.8 to 26 with all of the product's settings together, on 242f74c](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51723074755)).
`vmm/hv/tests/test_kcboot.py` does the same with made-up kernels in a few seconds and needs no download.

#### Which changes find their place by themselves

Read on the kernels of 10.7.5, 10.8.5, 10.9.5, 10.10.5, 10.11.6, 10.12.6, 10.13.6, 10.14.6, 10.15.7, 11.6, 12.5.1, 13.4.1, 14.6.1, 15.4.1 and 26.6.2, with the patches above.
"Fits" means that the change finds its place there. **Only on 15.8.3 has any of them run.**

| Change | How it finds its place | Fits | Elsewhere |
|---|---|---|---|
| No zeroing (`FRESH_MEMORY`) | function by name, then a number or a call | all 15 | |
| Page records in small steps (`PAGE_CHUNK`) | variable by name, then a number beside it | 10.14 to 26 | 10.13 and older have no late page records: leave out `delay_above_gb` too |
| Page records later (`PAGES_LATER`, `PAGES_PRIORITY`) | functions by name, the one call between them | 10.14 to 26 | the same |
| No wait between processors (`FAST_IPI`) | function and variable by name, then a comparison | 11 to 26 | stays as it is |
| Lazy timer (`LAZY_TIMER`) | table by name, room behind the code | all but 10.8 and 10.12 | no room there; stays as it is |
| Variables (`SET=NAME=VALUE`) | by name, only if the old value is right | `vm_page_bucket_count` all; `preheat_min_bytes` from 10.10; `vm_object_copy_delayed_paging_wait_disable` 15 and 26 | stays as it is |
| Shorter driver list (`TRIM`) | reads the list itself | all 15; the shorter list is whole | |
| Drivers left out (`KEXTS`) | driver names in a file, the list and each driver's header | 11 to 26 | 10.15 and older: only their entries go, their memory stays |
| Symbols left out (`LINKEDIT=0`) | the collection's own headers | 11 to 26 | stays in memory |
| Network card names (`netkey.py`) | Apple's entitlement text, then the two calls after it | 14 and 15; 26 with patch 0007 | 13 and older have no such check |
| Name lookups without libnetwork (`quiet_lookup`) | library by path, text, then the function's first byte | 15.8.3; needs a library cache | recovery up to 15.4.1 has no cache. 26 not read |
| **Pages used ahead (`UVM_VMM_AHEAD`)** | **a list of addresses, recorded in one start** | **one build, memory size and set of arguments** | **record it again for each** |
| **Warm lists (`guest/warm/24H241.txt`)** | **parts of the library cache, by build** | **15.8.3** | `mkbase.sh` makes a new list by itself |

So two of thirteen are tied to 15.8.3, and both are recordings that a script can make again. For new changes: a symbol's name and what the code does there, never an address, and stay out
when the place isn't the only one.

`keepsyms=1` is known to all.

**Processor model:** every kernel stops on a model it doesn't know, and the VMM passes on the Mac's own. Read in the source: the Coffee Lake of GitHub's Macs is known from 10.13 on, Ice Lake from 11 on. All from 10.7.5 on know Ivy Bridge, so patch 0008 can show that one (`UVM_VMM_CPU_MODEL=306a9`): needed up to 10.12 everywhere, and up to 10.15 on Macs of 2020.

**In the guest:**

| What | From | On older ones |
|---|---|---|
| Our process 1 (`uvm-pid1`) | 10.7 | nothing: it needs no library and only system calls that all of them have |
| `uvm-init`, agent, network, names | 13; 11 with patch 0005 | Below 10.15 also a build for the older system, another clock call and another way to start programs |
| `uvm-net` as its own program | 14 | up to 13 `uvm-init` should start the network itself. Its entitlement isn't needed there and may get it killed |
| Commands without vsock | | a small AHCI disk as the line between host and agent (patch 0009) |
| Memory disks for the writable parts | 11 | a copy of the disk for each VM, with the system volume writable |
| Name lookups (`dns.c`) | 10.7 | nothing, the same socket in all |
| Hand-over to Apple's launchd | 10.10, expected | 10.7 to 10.9: leave `/etc/rc.cdrom` out, and keep our sockets away from `/var/run` |
| One signature check, `SIP` value 0xFEF | all | older ones ignore the bits they don't know |

**What the recovery systems of 10.8 to 10.15 have** (`compat/ci/old-check.sh`, [run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51726499427), 10.8.5, 10.9.5, 10.10.5, 10.11.6, 10.12.6, 10.13.6, 10.14.6 and 10.15.7):

- The drivers for the AHCI disk and the e1000 card are in the kernel file of all eight. The serial card's is in none, only on the disk.
- Every library function that our programs call is there, but for one that is optional.
- `uname` is missing in all of them, and `curl` in 10.8 to 10.10. The test does without both; its web check then uses our own `lookup -t`.

**Libraries:** what Apple's recovery service sends for versions up to 15.4.1 has its libraries as single files and no cache; 26's has the cache. So
starts may be slower there than with the recovery system on a Mac's own disk, which has a cache in 15.8.3. Not measured. On those the step that signs the cache again has nothing to do.

### What "runs as expected" means

`compat/test/versions.py` tests all builds of `compat/test/plan.json`, one VM at a time. A build passes when each of these does:

1. **Boot:** the VM starts, and our agent reports from inside.
2. **Command:** the first command answers, and the system says it is the build that was asked for.
3. **Files:** 8 MB go in, are copied inside, and come back the same.
4. **Layer:** a second disk is mounted as a layer, and a program on it runs by its name.
5. **Name:** a name lookup finds an address.
6. **Web:** a web server answers a request made by name.
7. **Shutdown:** the guest halts when told to, and the VMM ends by itself.

It starts with the settings of `direct-boot.sh`. A build that doesn't come up is tried again with every change to its kernel off, then with each one off alone, so the
result names the one that doesn't fit. If it never comes up, the kernel's messages of one more start are kept. `compat/test/table.py` makes the table of the results.

It notes the time to the agent's report, the first command, the web answer and the shutdown. Each result is saved at once, so a run that was cut off goes on where
it stopped. `compat/test/test_versions.py` checks the script itself with a stand-in VM (passes on Linux). `base.sh`, which makes the disks from Apple's files, hasn't run on a Mac yet.

    compat/test/versions.py --vmm CHECKOUT --out DIR            # all builds that have no result yet
    compat/test/versions.py --vmm CHECKOUT --out DIR 22A380     # one of them

### Results of the fast start

Times count from the start of the VM and are medians. `compat/results/BUILD.json` holds each start, `compat/results/BUILD.txt` the logs' ends. GitHub's `macos-26-intel` Macs start the same guest
more slowly than its `macos-15-intel` ones (15.8.5: 8.96 s against 4.54 s to the first command), but Macs of one kind differ as much (15.8.5 took 2.94 s on another
`macos-26-intel` Mac), so a difference of a few seconds between two versions says little.

| macOS | Build | Mac | Starts | First command | Web answer | What fails or is open |
|---|---|---|---|---|---|---|
| 26.7.5 | 25G450 | macos-15-intel | 3 of 3 | 3.29 s | 5.34 s | nothing |
| 26.0 | 25A354 | macos-26-intel | 3 of 3 | 3.53 s | 5.34 s | nothing |
| 15.8.5 | 24H350 | macos-26-intel | 3 of 3 | 2.94 s | 4.53 s | nothing |
| 15.0 | 24A335 | macos-26-intel | 3 of 3 | 6.76 s | 9.34 s | nothing |
| 14.8.10 | 23J643 | macos-26-intel | 3 of 3 | 4.56 s | 6.79 s | nothing, since patch 0020 |
| 14.0 | 23A344 | macos-26-intel | 3 of 3 | 3.75 s | 6.02 s | nothing |
| 13.7.8 | 22H730 | macos-26-intel | 3 of 3 | 3.62 s | 5.76 s | nothing |
| 13.0 | 22A380 | macos-26-intel | 3 of 3 | 3.25 s | 5.30 s | nothing |
| 12.7.6 | 21H1320 | macos-26-intel | 3 of 3 | 4.71 s | 6.84 s | nothing |
| 12.0.1 | 21A559 | macos-26-intel | 3 of 3 | 3.44 s | 5.00 s | nothing |
| 11.7.11 | 20G1443 | macos-26-intel | 3 of 3 | 4.02 s | 6.69 s | nothing, since patch 0021 |
| 11.0.1 | 20B29 | macos-26-intel | 3 of 3 | 3.39 s | 5.45 s | nothing |
| 10.15.7 | 19H2 | macos-15-intel | 3 of 3 | 10.04 s | 14.84 s | nothing |
| 10.14.6 | 18G87 | macos-15-intel | 3 of 3 | 9.94 s | 16.24 s | nothing |
| 10.13.6 | 17G65 | macos-15-intel | 3 of 3 | 7.91 s | 12.98 s | nothing |
| 10.12.6 | 16G29 | macos-15-intel | 3 of 3 | 8.41 s | 12.29 s | nothing |
| 10.11.6 | 15G31 | macos-15-intel | 3 of 3 | 7.68 s | 11.26 s | nothing |
| 10.10.5 | 14F27 | macos-15-intel | 3 of 3 | 11.70 s | 16.58 s | nothing |
| 10.9.5 | 13F34 | macos-15-intel | 3 of 3 | 5.22 s | 9.28 s | nothing |
| 10.8.5 | 12F45 | macos-15-intel | 21 of 21 | 8.50 s | 15.02 s | nothing since patch 0022; before it 3 of 6 starts stopped before the first program |

### Order of work

1. 26, 14 and 13 (newest builds), then 12 and 11 after the two small changes to the guest programs.
2. The first builds of 11 to 14, from the restore images. Then whether 15.0's and 26.0's can be opened.
3. The loader for 10.15 and older, written and tried on Linux as far as that goes. Then 10.15 down to 10.9, then 10.8.
4. The security updates on top of 10.9 to 10.14, and the first builds that someone supplies.

Apple silicon has its own fast start (`docs/apple-silicon-boot.md` on its branch), so its half of the list waits for that.

<!-- RESULTS -->
## Results through firmware

All tested on `macos-15-intel` (Core i7-8700B, macOS 15.8.3 host), guests with 4 CPUs and 4 GB, `uvm-vmm` at 96323d9
and QEMU 11.2.0 with `-accel hvf`. **Menu** means that Apple's recovery system came up to its first screen; the seconds count
from power on to when the check saw it, and Apple's own boot loader takes a good part of them. "Net" means that the guest
got an address by DHCP. A **test disk** is made only from Apple's last combo update for that version. It has the kernel,
most drivers and launchd but no complete system, so it answers whether the version can run here, not whether it can be used.

| Version | Build | uvm-vmm | QEMU |
|---|---|---|---|
| 26 | 26.6.2 (25G83) | menu, 278 s, net | menu, 276 s, net |
| 15 | 15.4.1 (24E263) | menu, 132 s (`vmm.yml`) | menu, 140 s (`vmm.yml`) |
| 14 | Darwin 23.6.0 | menu, 272 s | menu, 240 s |
| 13 | Darwin 22.5.0 | menu, 223 s | menu, 210 s |
| 12 | Darwin 21.6.0 | menu, about 250 s | menu, 210 s |
| 11 | 11.6 (20G165) | menu, 282 s | menu, 195 s |
| 10.15 | 19H2 | menu, 294 s, net | menu, 352 s, net |
| 10.14 | 18G87 | menu, 312 s | menu, 293 s, net |
| 10.13 | 17G65 | menu, 451 s, net | menu, 225 s |
| 10.12 | 16G29 | menu, 231 s, net | menu, 232 s, net |
| 10.11 | 15G31 | menu, 211 s | menu, 184 s, net |
| 10.10 | 14F27 | menu, 202 s, net | menu, 161 s, net |
| 10.9 | 13F34 | menu, 231 s, net | menu, 180 s, net, with a Penryn CPU; stays black with the host's CPU |
| 10.8 | 12F45 | menu, 131 s, net | menu, 112 s, net, with a Penryn CPU; stops at the desktop with the host's CPU |
| 10.7 | 11G63 | menu, 132 s, net | menu, 180 s, net, with a Penryn CPU |
| 10.6 | 10.6.8 test disk | 64-bit kernel, 4 CPUs, drivers, USB keyboard, root disk mounted; its first program not seen yet | kernel (32 and 64-bit), 4 CPUs, drivers, network link; root disk not mounted yet |
| 10.5 | 10.5.8 test disk | not known: the one run, made before the settings below, ended without a result | 32-bit kernel, 4 CPUs, drivers, disk, network link; root disk not mounted yet |
| 10.4 | 10.4.11 test disk | 32-bit kernel, then it stops: Apple's update has no `IOACPIFamily` driver, and 10.5's doesn't fit | the same |

So 10.7 to 26 all reach their menu in both. For 10.4 the test disk is as far as Apple's own downloads go; the owner's
install disc is needed to say more.

Runs: [first pass](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51405523719), [26 and 11 to 14 in uvm-vmm](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51418169752),
[10.7 to 10.15](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51431183734),
[10.12, 10.13 and 10.15 with the e1000 card, 10.9 with a Penryn CPU](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51443533983),
[10.8 to 10.10 in uvm-vmm](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51449536372),
[10.7 in QEMU](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51467526777),
[10.7 in uvm-vmm](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51477625751),
[10.4 to 10.6](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51471776918),
[10.6 in uvm-vmm](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51482096058). Pictures and serial logs are in the job logs.


## What the versions needed

Found while making them boot; the settings are in `compat/versions.json` and the VMM changes in `compat/vmm-patches/`.

| Versions | What was in the way | What fixes it |
|---|---|---|
| 26 | The kernel must move away from memory that the firmware uses, and 26 no longer boots with a fixed address | OpenCore `ProvideCustomSlide` and `EnableSafeModeSlide` |
| 10.15 and older | No virtio network driver | An Intel e1000 card. Patch 0001 gives ours the parts that Apple's driver checks: PHY registers, the link interrupt and the EEPROM signature |
| 10.12 and older | The recovery images use Apple's old partition map, some with 2048-byte blocks | `compat/ci/todisk.py` copies the volume to a GPT disk |
| 10.8 and 10.9 on QEMU | They hang with the host's processor model | `-cpu Penryn`. `uvm-vmm` needs nothing here |
| 10.7 | OpenCore's HFS+ driver can't read a file that lies on the disk in more than eight pieces, and the kernel cache on Apple's recovery image does | `compat/ci/rewrite.sh` writes that one file again in one piece |
| 10.7 in uvm-vmm | Its services wait for the machine's UUID. With none in the firmware, macOS makes one from the network card, whose driver loads only after those services | A real `SystemUUID` in OpenCore's `PlatformInfo` |
| 10.7 and older | No kernel address randomization, so the kernel has one fixed place, which the firmware occupies | OpenCore `AllowRelocationBlock` |
| 10.6 | The kernel stops at once, before it can print anything, on a processor it doesn't know; the newest it knows is Sandy Bridge | OpenCore presents a Nehalem (`nehalem` in `variants.json`) |
| 10.6 and older | The kernel keeps one page for the firmware's memory map and later frees memory by it; UEFI firmware of today makes a longer one | OpenCore `RebuildAppleMemoryMap` and `SyncRuntimePermissions` |
| 10.4 to 10.6 test disks | With two disks the kernel numbers them in either order, so the name of the root disk changes from boot to boot | OpenCore and the system on one disk, root `disk0s2` |
| 10.6 and older, 32-bit kernels | With PAE paging the processor loads four page directory pointers when paging starts, and the VMM has to do that when it emulates the register write | Patch 0002 |

## Running the check again

`.github/workflows/compat.yml` boots each version on an Intel runner and says how far it got. It never runs by itself for
ordinary changes, because Intel runners are scarce and a full pass takes about two and a half machine hours. Start it:

- by hand: **Actions > macOS guest versions > Run workflow**. Leave the box empty for the full check (`compat/ci/full.json`), or paste a request
  such as `{"boot": [{"hv": "uvm", "versions": ["26", "10.15"]}]}` for a few versions. (The button appears once the
  workflow is on `master`.)
- from a work branch: change `compat/ci/request.json` and push.

A request entry takes `hv` (`uvm` or `qemu`), up to five `versions`, and optionally `variants` (names in
`compat/variants.json`), `secs` per boot, `verbose`, `nettrace` and `image: installed`. A version counts as booted when
its recovery screen is on the display (read with text recognition) or, for the test disks, when launchd has started our
first program. Each boot leaves its picture and serial log in the job log; `compat/ci/joblog.py` takes them out.

What each version needs (Mac model, OpenCore settings, network card) is in `compat/versions.json`.

## Where each version comes from

Only files that Apple itself serves are used, fetched from Apple at test time and never stored in this repository, a
release or a registry. Checked on 2026-12-23 by `compat/ci/inventory.py`.

| Version | Bootable recovery image from Apple | Full installer from Apple |
|---|---|---|
| 10.4 Tiger | none | none; only the 10.4.11 combo update for Intel |
| 10.5 Leopard | none | none; only the 10.5.8 combo update |
| 10.6 Snow Leopard | none | none; only the 10.6.8 combo update |
| 10.7 Lion | 10.7.5 (11G63) | `InstallMacOSX.dmg` on support.apple.com |
| 10.8 Mountain Lion | 10.8.5 (12F45) | `InstallMacOSX.dmg` on support.apple.com |
| 10.9 Mavericks | 10.9.5 (13F34) | none public (Apple's list of downloads leaves 10.9 out); Internet Recovery can install it |
| 10.10 Yosemite | 10.10.5 (14F27) | `InstallMacOSX.dmg` on support.apple.com |
| 10.11 El Capitan | 10.11.6 (15G31) | `InstallMacOSX.dmg` on support.apple.com |
| 10.12 Sierra | 10.12.6 (16G29) | `InstallOS.dmg` on support.apple.com |
| 10.13 High Sierra | 10.13.6 (17G65) | software update catalog |
| 10.14 Mojave | 10.14.6 (18G87) | software update catalog |
| 10.15 Catalina | 10.15 | software update catalog |
| 11 Big Sur | 11.6 (20G165) | software update catalog (11.7.11) |
| 12 Monterey | 12 | software update catalog (12.7.6) |
| 13 Ventura | 13 | software update catalog (13.7.8) |
| 14 Sonoma | 14 | software update catalog (14.8.10) |
| 15 Sequoia | 15.4.1 (24E263) | software update catalog (15.8.5) |
| 26 Tahoe | 26.6.2 (25G83) | software update catalog (26.7.5) |

macOS 26 is the last version for Intel. macOS 27 runs on Apple silicon only.

For a full 10.4, 10.5 or 10.6 guest, the disc has to come from its owner: a retail 10.5 or 10.6 DVD, or, for 10.4, the
grey install discs that came with an Intel Mac (the retail 10.4 DVD is PowerPC only).

## Guest agent and image build

`uvm` drives a guest through `uvm-agent` (see `spec/agent-protocol.md`). `uvm exec`, the build steps of `uvm.yaml` and the
runner host all go through it, so where the agent runs, commands and builds work, whatever GitHub's runner needs.

Tested so far on `macos-15-intel`: both builds of the C agent (one for 10.13 and later, one for 10.6 and later) pass the
protocol checks in `compat/agent/test.py` on the host. Disks for 10.7 and 10.8 build from Apple's packages without a VM in about 5 and 12 minutes,
and in uvm-vmm they start from their own disk up to launchd, which also starts the agent
([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51480183403)). No command has run through the agent in a guest yet,
because the network and other services of the system didn't start on those disks. The cause is found by comparing files
([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51485276787)): Apple's `BaseSystemResources` package holds only a list, and the installer copies the listed files from the
recovery system. The start files of `configd`, `kextd` and `syslogd` and the driver that the desktop waits for are among them.
`installdisk.sh` now copies by that list too; a boot with it is still to come.

| Guest | Agent | How a base disk can be made on Intel |
|---|---|---|
| 14 to 26 | Swift agent as shipped (built for macOS 14) | Apple's installer, run once in a VM. The system volume is sealed, so it can't be assembled from packages |
| 11 to 13 | C agent (`compat/agent`). Swift one only if its deployment target is lowered | same |
| 10.13 to 10.15 | C agent | unpack Apple's packages, or run the installer once |
| 10.7, 10.8, 10.10 to 10.12 | C agent | `compat/ci/installdisk.sh` unpacks Apple's packages into a disk with no VM and no clicks |
| 10.9 | C agent | an installer that its owner downloaded, or Internet Recovery inside the VM |
| 10.4 to 10.6 | C agent, 64-bit build from 10.6 up; 10.4 and 10.5 need an older Xcode for a 32-bit build | the owner's install disc |

`uvm build` itself starts from an IPSW, which exists only for Apple silicon. On Intel it starts from an existing disk or
image (`from: disk:` or an image reference), which is what the scripts above produce.

## GitHub's runner software

Read on 2026-12-23:

- GitHub documents macOS 11 or later for self-hosted runners.
- Runner 2.339.0 is built on .NET 8, whose supported list has macOS 14 and later; macOS 12 and 13 left it in 2024 and
  2025.
- The runner ships only Node 24, and Node 24's binaries need macOS 13.5 or later. JavaScript actions (`actions/checkout`
  included) therefore can't start on anything older, even where the runner itself does.

So macOS 14 is the oldest version that all three support, and 13.5 the oldest on which a normal workflow can be expected
to run (inferred from the build target, not tested). Older guests are for interactive use and for tests driven through
`uvm exec`, which doesn't need GitHub's runner inside the guest: a runner on the host, or in a newer guest, can start an
old guest and run commands in it.

## Apple silicon hosts

Read only. Nothing here was tested, since no hosted Apple silicon machine can boot macOS guests (see `hosts.md`).
Virtualization.framework decides this, not `uvm`, and it installs guests from Apple's IPSW files.

| Guest | Hosts | Source |
|---|---|---|
| 11 and older | none: macOS guests start with macOS 12 | Eclectic Light |
| 12, and 13.0 to 13.3 | macOS 12 or later. On M4, only with host macOS 15.2 or later | Eclectic Light |
| 13.4 to 15 | a host of the same version or later | MacStadium |
| 26 | macOS 15.6 or later; some 26.x builds also need a newer MobileDevice package (comes with Xcode) | MacStadium, Apple forum 819456 |
| 27 | macOS 26.6.2 or later (MacStadium); Apple says 26.6. macOS 15 hosts can't | MacStadium, Apple forum 830118 |

- `uvm` itself needs a macOS 14 host, so on Apple silicon its practical range is guests 12 to 27.
- An M4 host can't update a macOS 15 guest older than 15.4 to 15.4 or later; make a new guest instead.
- Installing an Xcode 27 beta on a macOS 26 host broke the installation of older guests in the summer of 2026
  (error 10007, forum 831868).
- Intel versions of macOS can't run under Virtualization.framework on Apple silicon at all.

Sources:
[MacStadium compatibility matrix](https://docs.macstadium.com/orka/orka-overview/compatibility-matrix),
[Eclectic Light, April 2026](https://eclecticlight.co/2026/04/29/virtualisation-on-apple-silicon-macs-is-different/),
[Eclectic Light on M4](https://eclecticlight.co/2025/04/21/the-perils-of-virtualisation-on-m4-macs/),
Apple developer forum [830118](https://developer.apple.com/forums/thread/830118),
[819456](https://developer.apple.com/forums/thread/819456),
[831868](https://developer.apple.com/forums/thread/831868),
[GitHub's runner requirements](https://docs.github.com/en/actions/reference/runners/self-hosted-runners),
[Node 24 build targets](https://github.com/nodejs/node/blob/v24.x/BUILDING.md),
[.NET 8 supported systems](https://github.com/dotnet/core/blob/main/release-notes/8.0/supported-os.md).
