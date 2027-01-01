# Timeline

Times are UTC. How the marks in the last column are meant is in [README.md](README.md). Runs are GitHub Actions runs of this repository unless it says otherwise.

## 23 December 2026: from an empty repository to a shell in macOS

| Time | Milestone | Figure | Source |
|---|---|---|---|
| 00:42 | The repository exists | | f911a571 |
| 00:51 | First research: manifests, registry, runners, and the limit of two macOS VMs for each Mac | | 72734231 |
| 01:07 | Plan to start VMs by restoring a saved state | 2 to 5 s | 73b31db9, estimate |
| 01:10 | The owner turns that down, and stock macOS images too: a real cold start of a purpose-built base in about 3 s | target 3 s | project notes |
| 01:19 | `uvm` as a command line tool: manifests, push and pull, run | | 1d93017e |
| 01:26 | Research: nobody has published a cold start of macOS in about 3 s | best stock start 11.2 s to SSH | eb9fcbf0, docs/boot-time.md |
| 02:39 | Decision for a trimmed macOS as the base | | 05f8ece8 |
| 02:57 | Release 0.0.1, built and published by Actions alone | PKG 4.6 MB | release v0.0.1 |
| 03:11 | Survey: no hosted CI starts macOS VMs on Apple silicon, GitHub's Intel Macs do | | 6151dfcf, docs/hosts.md |
| 03:28 | First experiments on GitHub's Intel Macs: QEMU, Apple's Virtualization.framework, OpenCore | | 8fd9a6ca |
| 03:38 | Our own VMM begins, from hyperkit | | e59bffa5 |
| 04:37 | Release 0.0.2 | | release v0.0.2 |
| about 09:50 to 10:12 | The first processor of our VMM never left its reset address: a control word was taken from a stray read | | 22fdd948, cba9a453 |
| 11:14 | macOS's boot loader starts the kernel in our VMM | | 43fd810a |
| 12:04 | Apple's own framework given up for Intel guests: its emulator lacks instructions that the kernel uses on device memory | | 32d2b17d, vmm/README.md |
| 12:41 | State told to the owner: kernel starts in our VMM, recovery fully in QEMU | kernel 16 s, QEMU 140 s | report |
| 13:10 | Release 0.0.3: exchangeable engines, images for both processors | | release v0.0.3 |
| 13:53 | Disk interrupts reach the guest: the routing was off by one | | b5f9115c |
| 14:54 | Fix for edk2 issue 10576, reviewed four times, in our firmware | stock 0 bytes, fixed 106 bytes | b3efc899, runs 51347896033 and 51356269513 |
| 16:41 to 17:05 | **macOS 15 recovery reaches its graphical screen in our VMM** | 132 s; kernel at 21 s | run 51384709610, log |
| 20:04 | The owner's idea: recovery itself may be all we need as the base | | project notes |
| 20:10 | First image made from recovery with our own program in it | | 2c47ea83 |
| 21:28 | Compilers work in recovery's files, a small iOS app compiles with 2 GB added | about 2 GB | d1174016, report, in a chroot |
| 22:08 | First table of macOS versions as guests: 10.10 to 26 start | | 1b91b93b |
| 23:11 | Release 0.0.4: the first installer with our VMM, for Intel | first process at 38 s | release v0.0.4 |
| 23:15 | **A root shell inside recovery**, over the serial line | 56 s | report; 003 to 011 of the first live session |
| 23:25 | Our shell starts from recovery's last boot script instead of waiting for launchd | 60.7 against 77.3 s | 53111ac2, `018.log` on 51446616445-live |

## 24 December: firmware, kernel, process 1

| Time | Milestone | Figure | Source |
|---|---|---|---|
| 00:27 | Our own program as process 1 instead of launchd | 35.0 against 47.3 s | ec1e5502, `028.log` on 51470727310-live |
| 00:59 | The edk2 fix passes on Apple silicon too | 300 of 300 lines each way; stock driver 0 | M5 Max, test app 0.0.1 |
| 01:20 | The owner points at firmware, boot loader and kernel; Apple's `container` has none of the first two | 17 to 19 s pass before the kernel | project notes |
| 01:34 | Work split into ten streams side by side | | project notes |
| 01:50 | 10.7 to 26 reach recovery's menu in our VMM and in QEMU | | 5b70627a, docs/guest-versions.md |
| 01:56 | The iPhone simulator reaches its home screen inside recovery | 11 to 18 min | report, screenshot |
| 01:59 | **The kernel started without firmware**, from a copy of memory taken at a normal start | 38.1 s, 13 of them for loading 3 GB | run 51484438707, report |
| 02:27 | Process 1, agent, network and name lookups as one compiled program | | f15aef58 |
| 02:57 | First profile of one start | 15.4 s from kernel to shell, 27.0 s of processor time | 51491198646-kernel, report |
| 03:03 | Firmware without filling freed memory | shell 30.6 against 37.6 s | c34da466, run 51498685485, one start each |
| 03:07 | Kernel messages off the serial line | 23.9 against 32.2 s | af830666, `117.log` on 51507746677-live |
| 03:58 | The owner asks whether Linux runners could speed things up | | project notes |
| 04:05 | Our own unchanged build of XNU reaches a shell | 43.1, 40.7, 41.9 against 43.6, 43.6, 60.7 s with Apple's | run 51498685485, log |
| 04:19 | Checks on Linux before any Mac job | under 30 s | 36593a89 |
| 04:23 to 06:32 | All work stands still: usage limit | 2 h 9 min | project notes |
| 06:53 | Our own kernel starts on Linux | | e44ef3eb and before, report |
| 07:00 | Silent serial line, trimmed firmware and an unpacked library cache together | 20.8 to 21.8 s | `119.log` on 51528037137-live |
| 07:03 | Licence find: 44 headers of Apple's corecrypto forbid passing our kernel on | | report |
| 07:09 | **Apple silicon: Apple's kernel reaches launchd through our own loader** | under emulation, no times | d9a5caa9, run 51527671518, log |
| 07:28 | **Direct boot reaches a shell** on Intel, with our own kernel | 27.5 against 57.4 s, with many debug messages | run 51527756360, log |
| 07:40 | Why Apple's kernel hung in the direct boot: no machine ID was handed over | | 866bd680, kboot 030 |
| 07:52 | Our VMM runs on Linux with KVM | small test kernel 200 of 200 | 39154efa, report |
| 08:30 | Our own program names the network card | network 0.15 to 0.2 s after the agent, before up to 9 s | c51194f1, report, two starts |
| 08:38 | Direct boot with **Apple's own kernel** | shell 16.3 against 39.3 s | `042.log` on 51534223624-kboot |
| 08:44 | First series of the direct boot | 8.2 s average of 5 against 18.1 to 18.8 (one 27.7) | `412.log` on 51542450532-kernel |
| 08:50 | GitHub's Macs get lost when processors of a VM are created; a 300-line program does it without our VMM | silent in about 30 s | run 51544570957, report |
| 09:27 | Direct boot with Apple's kernel, five of five | 10.3 s (9.9 to 10.8) | `440.log` on 51549538809-kernel |
| 09:59 | Timers and memory layout, found on Linux | 9.0 s (8.2 to 9.7) | `047.log` on 51554522371-kboot |
| 11:09 | Macs differ: the same build elsewhere | 11 to 15 s | report |
| 11:37 | launchd can take over later inside the running VM | 4 s with one job | report |
| 12:30 | Less memory set up by the kernel | 6.0 and 6.4 against 7.8 and 8.3 s | `061.log` on 51582079753-kboot |
| 13:23 | Shorter list of drivers | 6.96 against 8.32 s, 6 starts each | `466.log` on 51581846145-kernel |
| 13:36 | Test kernels built on Linux published with source and notices | | release test-kernel-c66f7c58050d |
| 13:57 | HFS+ instead of APFS as the root disk, all changes together | 3.55 s median (3.50 to 4.01) | `007.log` on 51597726132-hostbase |
| 14:17 | The owner asks for a record of every decision and a benchmark of each at the end | | docs/boot-decisions.md |
| 14:30 | The full set on two Macs | 4.04 against 5.77 s; 4.88 against 6.98 s | `071.log` on 51600046191-kboot and 51601790695-kboot |
| 15:52 | New target from the owner | 2.5 s inside a VM, 1 s on a Mac itself | project notes |
| 16:25 | Name lookups without 213 libraries | first web answer 5.1 against 7.3 s | `169.log` on 51617151300-live |
| 18:41 | 132 drivers left out, fixups done by the VMM | 3.62 against 5.31 s, 7 each | `505.log` on 51620132560-kernel |
| 19:24 | **First starts under 2.5 s** | 1.92 and 1.99 s, a quick Mac | `509.log` on 51641235054-kernel |
| 20:53 | Plain defaults | 2.46 s median (2.27 to 3.77) | `092` on 51660402005-kboot |
| 21:18 | Plain defaults with fewer buffer headers | **1.77 to 1.79 s**, 4 of 4, a quick Mac | `096.log` on 51667413330-kboot |
| 21:47 | **Apple silicon: first command on a real Mac** | **0.136 to 0.146 s**, 30 of 30 | M5 Max, boot test 0.0.6; no network, small RAM disk |
| 21:54 | A web answer as the VM's first command | 2.03 to 2.24 s after VM start | `195.log` on 51666170510-live |
| 23:06 | GitHub's signed Node runs in the small base with three of Apple's services | 3.7 s the first time, then 0.06 | live 199, report |

## 25 December: releases, windows, runners

| Time | Milestone | Figure | Source |
|---|---|---|---|
| 00:40 | Six small cuts in the kernel's start | 2.81 against 3.29 s, 5 pairs; nothing on a quick Mac | session 100 on 51689845087-kboot, `529.log` on 51687036025-kernel |
| 00:56 | Commands no longer end with status 129 after launchd takes over | failed 2 of 8 before, 0 of 8 after | live 204, 205 on 51684846461-live |
| 01:41 | The owner allows switching off checks inside the VM, as long as each can be switched on again | | docs/boot-decisions.md, S1 to S14 |
| 02:32 | First full round trip: build, push, pull, run | build 179 s, push 8 s, pull 96 s | run 51699883635, log |
| 03:08 | **Release 0.0.5: the fast start for Intel** | 2.7 to 4.1 s in its test | release v0.0.5, run 51709850428 |
| 03:35 | New defaults, five starts | 2.01 s median from the VMM's start (1.59 to 2.18); 2.07 from the command that starts it | `106.log` on 51711202870-kboot |
| 04:05 | **Apple silicon with the real base, disk, layers and network** | first command 0.141 s, web page 0.60 s, 45 of 45 | M5 Max, boot test 0.0.7 |
| 04:12 | An iOS app's unit tests pass inside recovery | 4 of 4; build 111 s, tests 87 s | `623.log` on 51673501263-xcode |
| 04:18 | A VM started from the Mac's own files | 2.76 s with the host's kernel | `010.log` on 51673436211-hostbase |
| 05:14 | A shared queue for GitHub's Macs, in the owner's order | | vmm/ci/mac_desk.py, 7070c2d7 |
| 05:55 | A program in the guest could end its own VM; closed | | d67693de |
| 06:05 | XNU 10.9.5, 10.13.6 and 10.15.7 from source start on Linux through our loader | 496 of 496 | run 51735314392, report |
| 06:18 | GitHub's runner program reaches GitHub from the small VM | needs three of Apple's services | `026.log` on 51728691260-runner |
| 07:02 | From the Mac's own files as fast as from recovery | 1.9 and 2.0 s | run 51729689984, report |
| 08:12 | macOS 26 as the host works again: the fault was an old script | | 99bcec19 |
| 12:31 | Guest memory from 2 MB pages, by choice only | 1.76 against 4.73 s on a slow Mac (13:43) | `554.log` on 51785132709-kernel |
| 12:58 | **macOS 10.9 to 26 start and take commands** | 3 of 3 each | docs/guest-versions.md on yqp5jv |
| 14:12 | **An iOS app's UI test passes inside recovery** | 338 s | `793.log` on 51729042549-xcode |
| 14:46 | Ten developer tools as layers pass fully | 5 to 530 MB each | docs/apps.md on apw05t, report |
| 14:56 | First windows on the owner's Mac: they open, everything is black | | M5 Max, boot test 0.0.8 |
| 15:32 | The black windows explained: every drawing command failed at the graphics card's newest level | "Task size too large" | run 51803909660, report |
| 15:44 | Drawing works at the card's level 1 | | run 51805535542, report |
| 16:09 | The repository goes under Apache-2.0 | | 51e69ea1 |
| 16:35 | The test app for the owner's Mac is built on Linux | 20 s | run 51814976331 |
| 16:57 | Release 0.0.6: Intel, macOS 15 and 26 as hosts | | release v0.0.6 |
| 18:16 | **Terminal shows in a window of the Mac and takes typing** | black for 31.5 s first | M5 Max, boot test 0.0.11 |
| 18:39 | Release 0.0.7: more like `docker run`, published ports | | release v0.0.7 |
| 18:46 | **A real GitHub Actions job runs in our VM** | 2 min 17 s from queued to done | runs 51829880629 and 51830546588 |
| 19:55 | Release 0.0.8: images from the Mac's own files | | release v0.0.8 |
| 19:58 | Blur works: the graphics card in a process of its own | | M5 Max, boot test 0.0.13 |
| 21:13 | Title bar, title and tabs right, with the dark look | | M5 Max, boot test 0.0.14 |
| 21:14 | A shell in the VM on the owner's Mac from outside, through their own tunnel and with a key | | M5 Max, boot test 0.0.14 |
| 21:23 | **The 30 s of black explained**: the window server holds back drawing until the login window says so, or 30 s pass | first drawing after 1.2 s with our call, 2 of 2 | live in that session, report |

## 26 December: runners through the package, Safari

| Time | Milestone | Figure | Source |
|---|---|---|---|
| 25 Dec 23:37 to 00:11 | The runner image passes every check on a Mac: built, pushed, pulled, network without root | built in 232 s; first command 3.4 to 4.2 s with that network, 3.3 to 3.7 without | run 51865289730; figures from docs/releases/0.0.9.md |
| 00:33 | An app's menus in the Mac's menu bar, and overlapping windows whole | | M5 Max, boot test 0.0.16, report |
| 00:51 | **A real job through the package's own `uvm-runner`**, image from the registry | 28 s from the VM's start to its end | runs 51871415498, log |
| 01:20 | Apps in a sandbox start: the key store no longer waits for a storage that a VM lacks | after 2.5 s | boot test 0.0.17, report |
| 02:27 | Web Browser shows pages on the owner's Mac, light and dark | Speedometer 3.1 56.0 ± 5.2, one run | M5 Max, boot test 0.0.20 |
| 02:35 | Release 0.0.9: runner images, a network without root, a writable layer for each VM | | release v0.0.9, run 51881436648 |
| 03:40 | **Safari's window opens**; every page is empty | | M5 Max, boot test 0.0.23 |
| 03:45 | uvm built on Linux, with our own Foundation, starts on a Mac; its check crashes on reading a property list | | run 51890084450, `docs/pkg-on-linux.md` |
| 03:55 | Safari's empty pages explained: the sound server of a VM without sound | a page with canvas and WebGL shows | session, 1e8bb115 |
| 03:58 | Release 0.0.10: the runner examples build from the PKG alone, a runner image with Node | | release v0.0.10, run 51890084450 |
| 04:04 | Copy and paste between the Mac and the VM | | each side alone in the session, 295ca19e |
| 05:05 | The guest's own menu bar shows in the whole screen | | session, b914536a |
| 05:42 | Release 0.0.11: `from: recovery:VERSION`, macOS 11 to 26 on Intel | | release v0.0.11, run 51900691673 |
| 05:46 | iOS unit and UI tests in new VMs, from layers made by their recipes | UI test 144 s | `808.log`, `809.log` on 51899910662-xcode |
| 05:57 to 07:15 | A VM killed while it writes starts again | 96 of 96; six of GitHub's Macs fell silent | run 51904901874, report |
| 05:53 to 21:01 | Everything else stands still: the account's allowance for the week is used up | | |
| 15:44 | The owner wants the Apple silicon work on master, and quicker releases | | project chat |
| 21:21 | Why GitHub's Macs fall silent: they wear out by VM starts | 120 of 152 Macs lost, most at the 15th to 20th VM | [silent-macs.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/host-base-i8co8m/docs/silent-macs.md), counted from the logs |
| 21:30 | The research on the other processor: what can run Intel code in a VM, and what can't | an open engine is the one way | [note](notes/other-processor-01-research.md) |
| 21:40 | One VM's four processors reused for 200 rounds on one of GitHub's Macs, which stayed up | others fell silent after 25 VMs | `056.log`, run 52010843493, report |
| 21:58 | **Release 0.0.12**: a preview for Apple silicon beside the package | | release v0.0.12 |
| 22:18 | The owner's order of work: start speed first, then every macOS from 11 to 27 on Apple silicon | | project chat |
| 22:33 | **Counted from the click for the first time** | Terminal 28.9 s right after installing, 3.9 and 3.8 s after that | M5 Max, boot test 0.0.28, log |
| 22:53 | Work on Intel Macs is halted, to save the account's allowance | | project chat |
| 23:46 | 0.0.13's first try fails its own check: files in `/opt` are lost at a restart | | 8c637e62, report |

## 27 December: start speed, twelve versions, macOS 11

| Time | Milestone | Figure | Source |
|---|---|---|---|
| 01:06 | A lab in a sandbox opens on the owner's Mac, after it had refused at its first try | | M5 Max, boot test 0.0.30 |
| 02:09 | Compiled graphics programs are kept | Terminal 3,966 → 2,630 → 2,245 ms | boot test 0.0.31, session, report |
| 02:56 | Two calls out of the VM for each signed pointer are left out | 2,342 → 1,681 ms; first command 135 → 104 | 0.0.32, session, report |
| 04:17 | Waits removed | 1,690 → **1,149 ms** | 0.0.33, session, report |
| 05:25 | macOS 12 to 15 have a working `/dev`; the test now works in a shell | 60 of 60 in twelve versions | 0.0.34, report |
| 06:23 | See-through menus again, with the graphics card in our own process | 1,149 against 1,151 ms | 0.0.36, report |
| 07:40 | The cut for Terminal alone is taken out again, at the owner's word | 830 ms, back to about 1,150 | 0.0.39 |
| 08:29 | The key store's pause, 2.5 s, becomes 50 ms | Web Browser 2,988 → 839 to 882 ms | report |
| 08:36 | **Terminal, Disk Utility and the browser open in twelve recovery systems, 12.0.1 to 27.3.1** | | session, report |
| 14:16 | Kept sandbox rules in every version | Web Browser 813 → 696 ms | 0.0.42, report |
| 15:39 | Safari opens again; the crash was our doing | | 0.0.43, report |
| 16:35 | One switch turns every protection on, from 12.6.1 to 27.3.1 | | 0.0.44, report |
| 16:43 | **macOS 11.3's own kernel for VMs starts** | first command 110 to 122 ms, 38 of 38 | [chapter 16](chapters/16-macos-11-to-27.md), report |
| 20:18 | `uvm` itself runs a command in a VM on the owner's Mac | 0.52 s | test build of 0.0.13, report |
| 20:47 | **macOS 11.0.1, 11.1, 11.2.3, 11.6 and 11.7.11 answer**, on the kernel for an iPad's chip | 140 to 143 ms, 10 of 10 each | report |
| 21:44 | Windows on 11.7.11 with the graphics card | | report |
| 22:43 | Work on Intel may go on where it helps | | project chat |
| 23:30 | Pictures on 11.0.1 and 11.3, by a helper that copies the screen | Terminal 2.3 and 1.3 s | report |
| 23:43 | **Intel code runs in a VM on the M5 Max** | 1.09 times Rosetta's time, nine jobs | report |

## 28 December: Intel macOS on Apple silicon, all of macOS

| Time | Milestone | Figure | Source |
|---|---|---|---|
| 01:32 | A fault of Apple's in `libdispatch` found and cured in 11.0.1 to 12.6.1 | one bit; 14 of 14 runs without a freeze | d0f5c904, report |
| 02:00 to 04:30 | 11.4's graphics drivers draw in 11.3, 11.2.3 and 11.0.1, in test VMs | 9 of 9, 11 of 11, 10 of 10 | report |
| 03:37 | Our own builds of the 10.9.5 and 15.6 kernels start on an emulated ARM machine | | [note](notes/2026-12-28-intel-kernel-on-arm-linux.md) |
| 04:29 | **Release 0.0.13**: `uvm` on Apple silicon, one package for both kinds of Mac, shared folders on Intel | `uvm run --rm` 0.26 to 0.28 s | release v0.0.13; `uvm-0.0.13-try-output.txt`, log |
| 04:49 | **Apple's Intel recovery of 10.15.7 answers commands on the M5 Max** | 1.17 to 1.35 s, 4 of 4 | log |
| 05:17 | 27.3.1's system volume, sealed in our VM, has the hash that Apple signs | 46.5 s | report |
| 05:41 | **All of macOS 27.3.1 starts**; first command 05:46 | 179 processes | report |
| 06:12 | **27.3.1's desktop** | | M5 Max, picture 25 |
| 06:18 | Our agent in Intel 10.15.7 | first command after 0.49 to 0.61 s, 4 of 4 | `agent-build-2/summary.txt`, log |
| 06:57 | The session on the owner's Mac ends by our own limit for its folder | | report |
| 14:17 to 15:14 | The two keys: the M5's controller doesn't know them, shown with a control | 3,796 keys listed, none of the two | [chapter 17](chapters/17-intel-on-apple-silicon.md#the-two-keys) |
| 14:59 | **The first window of an Intel macOS on Apple silicon** | after 125 s, 90 of them waiting for Bluetooth | picture 22, report |
| 16:10 | Apple's signing service answers our request for a ticket, after six refusals | | report |
| About 17:00 | Intel 10.9.5 (Mavericks), 10.10.5, 10.11.6 and 10.12.6 reach a shell | 1.1 to 2.2 s | report |
| 17:29 | 26.6.2's desktop | 7.7 s, first command 2.2 | `26.6.2-times.txt`, log |
| 17:40 | The kernel checks Apple's seal by itself; the jump over that check is gone | | 143e7c54 |
| 17:58 | The owner's final goal: every macOS released since 10.0.0 | | project chat |
| 17:58, 18:09 | 14.6.1's and 15.6.1's desktops | 6.0 and 5.8 s | `14.6.1-times.txt`, `15.6.1-times.txt`, log |
| 19:37 | Intel 10.15.7's Terminal | 7.0 s | 93c832cb, report |
| 19:39 | 13.6's and 12.6.1's desktops | 5.3 and 4.3 s | `13.6-times.txt`, `12.6.1-times.txt`, log |
| 20:26 | A window that starts any version, its Recovery or one of its apps | nineteen versions | boot test 0.0.48 |
| 20:49 | **All of Intel macOS 10.15.7 at its desktop on Apple silicon** | put on its disk in 108 s; desktop after 40 s, then within 10 | ec74cc01, report |
| 22:12 | Full 26.6.2, 14.6.1, 13.6 and 12.6.1 go from download to desktop in the app | | boot test 0.0.52, report |
| 23:57 | **One app out of all of 27.3.1, without the desktop** | Terminal 3.1 s, Calculator 3.35, Safari 3.85 | 3c961aac, report |

## 29 December: Rosetta, the oldest Intel systems, apps of the full system on Recovery's start

| Time | Milestone | Figure | Source |
|---|---|---|---|
| 02:05 | **All of macOS 11.7.11 starts**, on the kernel for an iPad's chip | desktop after 3.0 s, five starts | cc694af6, report |
| 04:55 | Terminal in the Intel recoveries from 10.7.5 to 10.14.6 | | report |
| 05:51 | **Intel programs run under Rosetta in the VM**, in all of 27.3.1 and in Recovery | a system call 3.5 → 0.14 µs after one more change | 919b6de3, report |
| 06:58 | **All of OS X 10.8.5**, by its own installer; 10.7.5 soon after | 434 and 220 s | 5c24c2f0, report |
| 07:07 | The owner's target: each job within 125 ms of Rosetta | | project chat |
| 07:13 | m1n1, unchanged, starts Apple's kernel in the VM | 8 of 8 starts of Recovery, 1 of all of 27.3.1 with each version | report |
| 08:09 | All 204 programs of 27.3.1 opened once; the icon crash found and cured | 44 do a small job of their own | 73ed0d1f, report |
| 10:23 | **A build under our engine takes Rosetta's time**, with macOS's own random addresses | 2.58 s against 2.52 to 2.58; four at once 0.77 against 0.71 | 01675044, report |
| 10:42 | The full system in the place of Recovery's, by `pivot_root` | first command 0.45 s against 1.0 | 41b30d7a, report |
| 11:36 | Intel 10.15.7's Recovery shows Terminal | 1.9 s; 125 s to the first window a day before | b67903f7, report |
| 16:13 | All 45 small jobs pass on that start, in a user's session | Notes 2.67 s from the click | 284290cf, report |
| 16:43 | Project Malum's tests show that NaN equals every number under Rosetta in our VM | 36 of 65 places | e5d0a973, report |
| 17:37 | Cured; our own test had asked itself | all four of Malum's programs right | 13281a15, report |
| 18:48 | Every full macOS from 12 to 26 answers in under a second | 0.63 to 0.94 s, from 2.2 to 2.7 | report |
| 20:41 | The owner's first priority: unattended tests of every macOS since 10.7 | | project chat |
| 21:53 | Automatic tests, 10.7 to 27, behind one button | | boot test 0.0.62 |
| 22:30 to 23:30 | The owner's first run | all 16 Apple silicon Recoveries start; 108 Intel apps opened, 4 failed | M5 Max, report |

## 30 December, until 03:30

| Time | Milestone | Figure | Source |
|---|---|---|---|
| About 00:50 | All of 10.15.7 by Apple's own installer, on Apple's newer file system | under 8 minutes | report |
| 01:09 | Apps of the full 27.3.1 on Recovery's start, from the window | 2.3 to 2.7 s from the click | boot test 0.0.64, report |
| 01:54 | A fault of our own Intel engine, in every build since 0.0.62, found and cured | 86 of 4,000 stores wrong, then none; Linux only so far | 9d3e4e36, report |
| 02:38 | 11.4's graphics drivers on by default in 11.0.1, 11.2.3 and 11.3, with a switch, at the owner's word | | boot test 0.0.67; not yet run in this form on the Mac |
| 02:51 | The two borrowed libraries of all 33 releases of macOS 11 agree with Apple's cache, word by word | | b5f0b6a6, on Linux |
