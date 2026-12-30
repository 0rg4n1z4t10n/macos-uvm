# Measured on a real Apple silicon Mac

## Twelve versions of macOS, up to the first command

The owner's M5 Max, 27 December 2026, in a sandbox, mains power, power mode not readable, load 2 of 18 processors, one VM at a time, five starts each. The small system: Apple's RAM disk of that version with our own first program in it,
the kernel copied, 4 processors, no window. Milliseconds, the middle of five.

| macOS | Whole start | Kernel to the first program | First program to the answer | Whole start before the changes of 0.0.34 |
|---|---|---|---|---|
| 12.0.1 | 128 | 46 | 22 | 133, without a working shell |
| 12.6.1 | 140 | 59 | 23 | 141, without a working shell |
| 13.0 | 161 | 63 | 21 | 1814, without a working shell |
| 13.6 | 137 | 68 | 24 | 1802, without `/dev` |
| 14.0 | 136 | 69 | 24 | 1801, without `/dev` |
| 14.6.1 | 138 | 70 | 24 | 1810, without `/dev` |
| 15.0 | 285 | 93 | 144 | 1956, without `/dev/null` |
| 15.6.1 | 310 | 85 | 171 | 1987, without `/dev/null` |
| 26.0 | 322 | 87 | 180 | 329 |
| 26.6.2 | 357 | 78 | 189 | 349 |
| 27.0 | 215 | 72 | 47 | 223 |
| 27.3.1 | 220 | 87 | 38 | 227 |

60 of 60 starts answered. In 60 more a shell wrote to `/dev/null`, read from `/dev/zero` and `/dev/random` and wrote and read a file on another file system: 60 of 60. The first start of a version after a while takes up to 0.2 s more.
In 15 and 26 the last step isn't a wait: their disks hold more separate, compressed libraries, and unpacking them takes about three times the samples of 14 and 27. Our own base isn't compressed.
No window was opened in a version other than 27.3.1.

## macOS 11, up to the first command

The same Mac, 27 December 2026, in an experiments session, power mode not readable, load 2 to 5, one VM at a time, one processor, 10 starts each. The middle: 11.0.1 140 ms, 11.1 141, 11.2.3 143, 11.6 143. 11.3 with 1, 2, 4 and 8 processors: 112 to 122 ms, 38 of 38.

## macOS 11, from the click to the first picture

As above, pictures looked at. 11.0.1 to 11.6 draw with the processor. 11.3's times of 28 December are from the log, their pictures weren't looked at.

| macOS | App | Processors | Starts | ms |
|---|---|---|---|---|
| 11.3 | Terminal | 2 | 5 | 1310 to 1350 |
| 11.3 | Safari | 2 | 1 | 1890 |
| 11.3 | Terminal, 28 December | 8 | 2 | 1025, 1037 |
| 11.3 | Terminal, 28 December | 4 | 2 | 1017, 1056 |
| 11.3 | Terminal, 28 December | 2 | 2 | 1137, 1152 |
| 11.0.1 | Terminal | 4 | 3 | 2310 to 2340 |
| 11.0.1 | Terminal, with the key store | 8 | 3 | 2247 to 2303 |
| 11.0.1 | Safari | 8 | 1 | 3580 |
| 11.1 | Terminal | 8 | 3 | 2274 to 2305 |
| 11.2.3 | Terminal | 8 | 1, after a first one of 3091 | 2441 |
| 11.6 | Terminal | 8 | 3 | 2436 to 2616 |
| 11.0.1 | Terminal | 1 | 2 | 3360, 3510 |
| 11.0.1 | Disk Utility | 4 | 1 | 2270 |
| 11.7.11 | Safari | 4 | 15, some with other work in the VM | 3940 to 5090, most about 4000 |

11.7.11's Terminal has no figure here. With the graphics card its window was missing in every second picture then; on 30 December it was there in 10 of 10 starts, about 1.3 s after the click, but at half its size (broken.md).

One and two pixels for each point, plain screen, from the click, starts in turns, load 6 to 8, 30 December 2026:

| macOS | Starts | One pixel, middle (range), ms | Two pixels |
|---|---|---|---|
| 11.0.1 | 4 each | 1104 (1087 to 1972) | 1116 (1099 to 1155) |
| 11.3 | 4 and 4 of 6 | 1142 (1087 to 1729) | 1105 (1098 to 1341) |
| 11.7.11 | 7 each | 1116 (1104 to 1176) | 1130 (1119 to 1178) |

Typing twenty letters and four seconds of scrolling in 11.7.11: pictures come as often (25 or 26 a second), each takes 6 ms longer, and the window server needs 1.3 s of a processor for the scrolling instead of 0.3. The start disk on a disk instead of in memory costs macOS 11 about 0.05 s (5 pairs).

11.7.11's Terminal with the graphics card, starts in turns with the plain screen (one pixel for each point), 30 December 2026, load 6 to 13, M5 Max:

| Card | Starts | Plain screen, middle (range), ms | Card |
|---|---|---|---|
| one pixel for each point, all pixels of the screen | 7 each | 1149 (1124 to 1172) | 1203 (1175 to 1211) |
| one pixel for each point, a quarter of the pixels | 7 each | the same | 1181 (1161 to 1193) |
| two pixels for each point (`dot-pitch`) | 7 each | 1113 (1106 to 1556) | 1176 (1139 to 1194) |

Four seconds of scrolling, one run each, the window server's processor time: plain screen 0.44 and 0.40 s, card with one pixel for each point 0.07 and 0.08 s, with two 0.10 s. Our own program beside it: 0.11 and 0.10 s, 0.04 s, 0.05 s.

With the A12Z's registers answered inside the VM, 28 December 2026, 4 processors, each version in turns with a build without that change, the first start of each left out:

| macOS | App | Starts | With, middle (range), ms | Without |
|---|---|---|---|---|
| 11.0.1 | Terminal, plain screen | 4 each | 1019 (945 to 1022) | 2405 (2386 to 2446) |
| 11.7.11 | Terminal, plain screen | 6 each | 1036 (1024 to 1115) | 2344 (2330 to 2358) |

What the copying helper of 11.0.1 to 11.3 costs is in [note 55](../journey/notes/apple-silicon-55-what-the-helper-costs.md).

## Four ways to start on 27.3.1, 27 December 2026

The same Mac, 10 starts of each in turns, the middle in ms.

| | Disk Utility | Web Browser | Terminal |
|---|---|---|---|
| as in 0.0.45, round 1 | 687 | 635 | |
| `ROOT=memory` | 648 | 632 | |
| no window made ahead | 701 | 642 | |
| `UVM_THREADS=plain` | 693 | 640 | |
| as in 0.0.45, round 2 | 694 | 634 | 973 |
| `ROOT=memory` | 652 | 638 | 987 |

## Terminal in 1.1 s (boot test 0.0.33)

The owner's M5 Max, 27 December 2026, in a sandbox, on mains power, power mode not readable, load 4 to 5 of 18 processors, ten starts of Terminal each in turns, without a first one. Milliseconds: middle (lowest, highest).

| | As boot test 0.0.32 | 0.0.33 |
|---|---|---|
| A program for the app's windows | 71 (66, 73) | 3 (3, 3) |
| The VM's start up to our agent's first answer | 90 (89, 92) | 84 (82, 88) |
| launchd and the window server | 449 (427, 454) | 252 (245, 260) |
| The app opens its first window in the VM | 758 (744, 784) | 720 (701, 728) |
| Its first real picture is on the Mac | 253 (242, 262) | 88 (77, 105) |
| **From the click to the picture** | **1690** (1680, 1710) | **1149** (1132, 1173) |

Again with 0.0.34's code on the Mac's side, load 3 to 5, ten starts each in turns: 1107 (1056, 1162), 0.0.33 1109 (1069, 1601), 0.0.32 1666 (1573, 1824). The system disk was still 0.0.33's.

In the new way the app starts while the window server is still busy, so its own step has more to wait for than before. Three starts each of other apps, the second and third: Disk Utility 0.82 s, Startup Disk 0.70 s.
With every protection back on (`UVM_VMM_SECURE=1`) Terminal takes 5.3 s (5.25, 5.25 and 6.5 for the first of three starts, load 5, 0.0.36's code on 0.0.32's system disk). The 4.1 to 4.2 s that stood here were two starts in which launchd's small tasks were
still left out (`UVM_TASKS=15`).

What each step brought, measured one after the other on top of the ones before, in turns with the way before it:

| Change | From the click to the picture, ms | Starts each |
|---|---|---|
| macOS's list of apps kept, the app starts once the window server answers, `open` beside it, the screen's size known | 1619 → 1250 | 8 |
| The Mac's side asks the VM less often while launchd takes over | 1250 → 1233 | 7 |
| The window server starts with launchd; seven programs before launchd's first service beside it or left out; no script for the data volume | 1233 → 1187 | 7 and 8 |
| `uvm-init` without its 20 ms | launchd 291 → 279, nothing in all | 8 |
| Memory taken over ahead by one more processor | 1238 → 1193, and 1215 → 1173 | 10 and 7 |
| Signed pages not compared with their checksums | 1162 → 1131 | 10 |

Without a gain: `wfi=0` 1230 against 1221 (8 each), six and eight processors 1119 and 1134 against 1124 (9 each), one set of keys 1240 against 1236 (10 each), six services started by hand 1127 and 1128 against 1139 (8 each).

## The app itself, boot test 0.0.32

The same Mac, 27 December 2026, from the app, in high power mode, five starts each in turns without the first round. Milliseconds.

| | From the click to the picture |
|---|---|
| As 0.0.32 is | **1422** (1391, 1445) |
| All calls for keys, as in 0.0.31 | 2481 (2467, 2502) |
| The graphics card in Apple's own process | 2327 (2301, 2444) |
| As 0.0.30 did it | 4046 (3998, 6370) |

Where the 1422 go: 5 our helper, 70 a program for the windows, 124 the VM's start, 443 launchd and the window server, 254 "the app is told to start", 451 its first window, 68 the picture. The app is about 0.25 s faster than the
sandbox, where macOS doesn't start the window's program ahead of time.

## The kernel's calls for keys, left out (boot test 0.0.32)

The owner's M5 Max, 27 December 2026, in a sandbox, on mains power, power mode not readable, load 5 to 7 of 18 processors, eight starts of Terminal each in turns, without a first one. Milliseconds: middle (lowest, highest).

| | Left out | All calls | Left out, one set of keys | All calls, keys per process |
|---|---|---|---|---|
| The VM's start up to our agent's first answer | 105 (102, 107) | 135 (133, 140) | 104 (102, 106) | 151 (150, 154) |
| launchd and the window server | 470 (432, 485) | 870 (846, 873) | 443 (431, 474) | 1147 (1114, 1157) |
| The app opens its first window in the VM | 460 (455, 490) | 697 (673, 707) | 471 (439, 505) | 835 (817, 841) |
| Its first real picture is on the Mac | 241 (236, 249) | 247 (229, 264) | 243 (232, 261) | 249 (240, 260) |
| **From the click to the picture** | **1678** (1662, 1732) | **2342** (2287, 2400) | **1681** (1647, 1743) | **2770** (2747, 2827) |

The second column is one set of keys with all calls, as 0.0.31 does it. One start each of other apps from its second on: Disk Utility 1.4 s, Startup Disk 1.3 s, Web Browser 3.3 s.

## Boot test 0.0.28: Terminal, from the click to the picture

The owner's M5 Max, 2026-12-26, by hand, one start each. Milliseconds. Earlier figures for app starts left out the Mac's side and the last step, so they can't be compared with these.

| Step | Right after installing | Again | App opened anew |
|---|---|---|---|
| The Mac's side: helper, app's program, kernel's file | 215 | 81 | 79 |
| The base disk, and the disk with our programs | 24,899 | 1 | 0 |
| The VM's start up to our agent's first answer | 289 | 178 | 167 |
| launchd and the window server | 1,087 | 1,047 | 1,050 |
| The Dock's place, and the app is told to start | 277 | 259 | 263 |
| The app opens its first window in the VM | 2,120 | 2,252 | 2,066 |
| Its first real picture is on the Mac | 21 | 76 | 164 |
| **All** | **28,910** | **3,895** | **3,789** |

## Boot test 0.0.11: Terminal in a window of the Mac

The owner's M5 Max, macOS 26.7.2, 2026-12-25, by hand, a handful of starts.

- **Terminal shows, takes typing and runs commands.** Its window opens at 2.7 s and stays black until 31.3 to 31.5 s, the same in every start and
  whether or not he clicks or types.
- **The drawing check saw only black** in all five ways to fetch pictures. It ended at 26 s, too early to see the first picture.
- **Card mode 1 ran without a crash.** Mode 2 had ended the process in 0.0.10.
- **The key store gave no answer within 8 s**, with and without promised storage and `-restore`.
- What else he found is in [window-tests.md](window-tests.md).

## Boot tests 0.0.8 and 0.0.9: windows, and the first command at once

The owner's M5 Max, macOS 26.7.2, 2026-12-25, both in **low power mode**, so not comparable with 0.0.7 below. Same guest. Medians of five starts,
milliseconds from the start of our tool.

| Start | 0.0.8: agent ready, command | 0.0.9: agent ready, command | 0.0.9: web answer, https |
|---|---|---|---|
| Base on our disk device | 156, 208 | 193, 199 | - |
| Base mapped as a RAM disk | 141, 192 | 194, 200 | - |
| Base on our disk device, read anew | 208, 262 | 245, 254 | - |
| Disk, two layers | 157, 215 | 200, 211 | - |
| Disk and network | 158, 209 | 191, 194 | 884, 1265 |
| RAM disk and network | 143, 195 | 202, 205 | 913, 1282 |

- **The first command takes 3 to 7 ms after the agent is ready instead of 51.** Our first process is arm64e since 0.0.9, so the kernel maps the
  library cache once and not again for the first command. Part of that work moved in front of the agent: the total gain is about 10 to 15 ms.
- **The web answer is half curl's own start:** `curl --version`, run twice, takes 412 to 419 ms, the fetch itself 279 to 354.
- **`uvm-start`:** first command after 201 and 210 ms, and the guest ended by itself when asked to.
- **Windows open, but everything is black:** window server after about 1.5 s, Terminal's window with bash in it, a typed command ran in it. No pixel
  is lit, neither in the guest's own picture nor in ours. The window server ended 19 to 30 s after its start and came back.
- **Web Browser shows no window:** `secinitd` waits for `containermanagerd`, and that for the key store's driver.
- **The start with all protection on still fails:** in 0.0.8 the command was killed (status 137), in 0.0.9 our arm64e first process was (reason
  namespace 28, 0x105). Under emulation 0.0.8's start worked, but there all processes share one set of keys. 0.0.9's wasn't tried there.

## Boot test 0.0.7: the real base, with network and layers

The owner's M5 Max, macOS 26.7.2, 2026-12-25, high power mode. Guest: Apple's recovery system 27.3.1 as the base, our first process, 4
processors, 4 GB. Milliseconds from the start of our tool, lowest to highest of five starts.

| Start | Kernel entered | Agent ready | First command answered | First web answer | First https answer |
|---|---|---|---|---|---|
| As 0.0.6's best (small RAM disk) | 8 to 11 | 123 to 127 (first 181) | 133 to 138 (first 192) | - | - |
| **Base on our disk device** | 17 to 18 | 106 to 112 | **141 to 150** | - | - |
| Base mapped as a RAM disk | 16 | 99 to 106 | 133 to 142 | - | - |
| Base on our disk device, read anew from the Mac's disk | 17 to 18 | 155 to 166 | 191 to 202 | - | - |
| Base as a RAM disk, read anew | 6 to 7 | 134 to 138 | 170 to 173 | - | - |
| Disk, one layer | 17 to 18 | 107 to 112 | 148 to 155 | - | - |
| Disk, two layers | 17 to 18 | 107 to 111 | 146 to 155 | - | - |
| Disk and network | 18 | 109 to 111 | 144 to 148 | 593 to 621 | 754 to 850 |
| RAM disk and network | 6 to 17 | 91 to 102 | 126 to 137 | 565 to 621 | 730 to 868 |

- **45 of 45 starts answered.** `uvm-start`, the command that uvm calls, answered after 149 and 155 ms, and its layer's command ran.
- **The first command takes about 35 ms, later ones less than 5**, against 11 for the first one on the small RAM disk. Probably because it is the first program that maps
  recovery's library cache.
- **The web answer is mostly not the network:** curl counts about 175 ms of the 440 between the first command and the answer.
- **The start with all protection on failed** (status 137). Repaired since, seen working under emulation only.
- **TERM didn't end the VM within 10 s:** the guest halts its processors and nobody told the monitor. Repaired since, not seen on a Mac yet.

## Boot test 0.0.6: our first process answers a command

The owner's M5 Max, macOS 26.7.2, 2026-12-24. Same guest, with our own first process in front of Apple's launchd. Milliseconds from the start
of our tool, five starts each, no network and no real disk.

| Start | Kernel entered | First program | Agent ready | First command answered |
|---|---|---|---|---|
| As 0.0.5 | 66 to 68 | 248 to 249 (one 136) | - | - |
| Image4 waits set to 0 | 63 to 69 | 139 to 145 | - | - |
| Disk mapped | 24 to 28 | 97 to 106 | - | - |
| Disk and kernel mapped | 6 (first 10) | 83 to 88 (first 168) | - | - |
| **Our first process, 4 processors, 4 GB** | **9** | **99 to 103** | **128 to 131** | **140 to 143** |
| Never interrupted for sampling | 9 | - | 128 to 131 | 140 to 143 |
| Own keys for each process | 9 to 10 | - | 126 to 131 | 137 to 143 |
| 1 processor | 9 | - | 131 to 132 | 143 to 144 |
| 2 processors | 9 to 12 | - | 127 to 134 | 139 to 146 |
| 2 GB | 9 | - | 125 to 128 | 136 to 140 |

- **30 of 30 starts with our first process answered**, in 136 to 146 ms.
- **What each change was worth:** no Image4 waits about 100 ms, disk mapped about 40, kernel mapped about 15.
- **Where the rest goes:** 9 ms until the kernel runs, about 90 in the kernel, 28 from the first program to the agent, 12 for the command.
- **No measurable difference:** number of processors, 2 or 4 GB, one key set for all or one for each process, sampling.
- **The start with every device of Apple's tree panicked** in the driver of the PCI bus's interrupts. That start had no PCI bus from us, so
  the test was wrong, not the tree. The whole tree must always come with our bus.

## Boot tests 0.0.12 and 0.0.13

**These leave out the preparation and the last step.** The figures for apps, here and above, up to 0.0.27 begin when the VM starts, after the disks and the kernel's file were made anew, which happened at every start.
"First window" is the window in the VM, not its picture on the Mac. From 0.0.28 on the count goes from the click in the app to the first real picture on the Mac.

On the same M5 Max, 2026-12-25, each start opening Terminal. Seconds from the VM's start.

| | 0.0.12, usual | Window server 5 s later | Dark look asked for | 0.0.13, usual | 0.0.13, card in a process of its own |
|---|---|---|---|---|---|
| The window server is up | 1.2 | 6.2 | 1.3 | 1.5 | 1.2 |
| Terminal's first window | | | | 3.1 | 3.1 |
| The first real picture | 31.2 | 36.7 | 31.4 | 31.3 | 31.8 |
| The title bar | See-through | See-through | See-through | See-through | Blurred, without its color |

- **The picture comes 30 s after the window server's start, whatever the age of the VM.** The same under emulation on a GitHub Mac, there about 35 s after it takes connections.
- **Boot test 0.0.14**, with the dark look and the card in a process of its own: window server 1.4 s, first window 3.7 s, first picture 31.9 s. Title bar and new tabs are right.
- **The cause of the 30 s, found in the running VM of 0.0.14:** nobody tells the window server to begin. With that call its first picture came 1.2 s after its start (2 of 2), without it after 30.x s (3 of 3).
- **Cmd+T ended Terminal** in 0.0.13 in `CA::Layer::set_sublayers`, called while AppKit builds the tab bar.

## The real base, under emulation only

Apple's recovery system 27.3.1 as the base, on GitHub's Macs under QEMU, where times mean nothing. It answers commands with the base mapped
as a RAM disk and with the base on our disk device. With our network card and gvproxy it gets an address and fetches pages over http and
https. Two extra disks are mounted as layers, their folders are on the agent's PATH, and a program with only an ad hoc signature runs from
one.

## Boot test 0.0.5

Boot test 0.0.5 on the owner's Mac, 2026-12-24: M5 Max, macOS 26.7.2. Guest: Apple's kernel from macOS 27.3.1 with recovery's RAM
disk. "First program" is the first instruction of macOS's own launchd. No command of ours ran in the guest yet.

| Milliseconds, 4 processors, 4 GB | On battery, low power mode | Plugged in, high power mode |
|---|---|---|
| Our tool starts, places kernel and disk by copying | 78 to 79 | 60 to 62 |
| The same with the disk mapped | 22 to 26 | 16 to 18 |
| From there to entering the kernel | 4 | 3 to 4 |
| Kernel to first program | 106, 210, 210 | 182, 186, 179 |
| Kernel to first program, 1 processor, 2 GB | 209, 101, 205 | 173, 175, 173 |
| **Total, disk mapped** | **241 to 245** | **201 to 203** |

- **Nothing in Hypervisor.framework stands in the way.** The public entitlement and an ad hoc signature were enough. Creating the VM takes
  0.2 ms, one trip out of the guest 0.86 µs.
- **Quiet starts fall into two groups about 100 ms apart.** One of 18 was fast when plugged in (76 ms), four of 18 on battery. The profile
  has the first processor waiting for 59% of a slow start.
- **The cause, confirmed under emulation:** at each start the `Image4` driver writes about ten settings and looks every 10 ms whether the
  write is done. The start with a log shows gaps of 10.07 ms there. A fast start is one where each write was done at the first look
  (inferred from the driver's code). With the wait set to 0 in memory, no write needed a second look.
- **Per-process keys stopped at once** in 0.0.5: the kernel asked for the default keys (call `0xc1000001`), which our monitor didn't answer.
  XNU's document on these calls gives the answer: default A key, B key, user diversifier and G key in `x1` to `x4`.
- **"Fewer checks" was mislabelled.** Its options were in the wrong order, so it started the variant with every device listed. That one
  restarts after about 80 ms, twice out of two. It says nothing about fewer checks. The next version compares each start with its label.
- **After the first program, Apple's launchd is slow in this setup:** its first job starts after about 0.2 s more, the restore tool after
  0.4 s. With the log on, so these are upper limits.

## 0.0.30's session: what is kept from an earlier start

The owner's M5 Max, 27 December 2026, on mains power, power mode not readable from the sandbox, load about 3 of 18 processors. Each start opens Terminal, in turns, without a first one each. Milliseconds: the middle, and the
lowest and highest. The sandbox adds about 0.25 s that the app doesn't have: macOS doesn't start the window's program there ahead of time.

| | As 0.0.30 | Mac's and VM's compiled graphics programs kept | and fewer tasks | and reading ahead |
|---|---|---|---|---|
| launchd, the window server | 1268 (1244 to 1282) | 1058 (1015 to 1064) | 978 (956 to 982) | 858 (824 to 860) |
| Terminal's first window | 1990 (1437 to 2007) | 788 (766 to 812) | 774 (768 to 803) | 628 (610 to 631) |
| From the click to the picture | 4181 (3937 to 4233) | 2618 (2593 to 2699) | 2530 (2503 to 2592) | **2254 (2207 to 2301)** |

The columns come from different rounds, each with its own comparison. All in one round, while the Mac had other work (load 4 to 8): 4295 (4126 to 4541) as 0.0.30, 4239 without anything kept, 2479 (2308 to 2574) with all of it.

## 0.0.37: Terminal from its third start on

The owner's M5 Max, 27 December 2026, on mains power, power mode not readable from the sandbox, load about 5 of 18 processors, in turns. Milliseconds from the click to the first real picture, six starts each.

| Terminal finds | Middle |
|---|---|
| no settings, as in every start until 0.0.36 | 1234 (another round: 1262) |
| the settings of its first start | 1140 |
| the settings of its second start | **830** (812 to 896) |

With the finished build, one start after another: 1969 (nothing kept yet), 1124, 789, 843. All of it in the sandbox of the experiments session. In the app itself it isn't measured yet.

## Terminal, Disk Utility and the browser in twelve recovery systems

The owner's M5 Max, 27 December 2026, experiments session, mains power, power mode not readable from the sandbox, load 5 of 18 processors, one VM at a time, the code of 0.0.40. Milliseconds from the click to the first real picture on the Mac.
"First" is the app's very first start in that system, "later" the middle of the next five (lowest to highest), all versions and apps in turns.

| macOS | Terminal, first | later | Disk Utility, first | later | Browser | first | later |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 27.3.1 | 2190 | **1143** (1134 to 1158) | 1330 | **861** (829 to 888) | Web Browser | 1310 | **838** (823 to 891) |
| 27.0 | 1463 | **1176** (1150 to 1223) | 957 | **897** (842 to 913) | Web Browser | 970 | **899** (895 to 916) |
| 26.6.2 | 2891 | **1175** (1163 to 1212) | 1413 | **727** (722 to 778) | Web Browser | 1410 | **888** (869 to 921) |
| 26.0 | 2800 | **1608** (1546 to 1623) | 1203 | **778** (751 to 798) | Web Browser | 1358 | **874** (859 to 881) |
| 15.6.1 | 1709 | **861** (785 to 877) | 1076 | **710** (643 to 717) | Safari | 1243 | **947** (838 to 949) |
| 15.0 | 2018 | **859** (758 to 875) | 1113 | **686** (600 to 729) | Safari | 1303 | **956** (864 to 974) |
| 14.6.1 | 1757 | **845** (767 to 847) | 1000 | **675** (583 to 676) | Safari | 1298 | **968** (904 to 980) |
| 14.0 | 1664 | **820** (771 to 837) | 1014 | **653** (609 to 674) | Safari | 1222 | **813** (809 to 910) |
| 13.6 | 1396 | **743** (684 to 769) | 887 | **590** (583 to 614) | Safari | 1130 | **811** (719 to 828) |
| 13.0 | 1384 | **739** (649 to 758) | 889 | **591** (496 to 613) | Safari | 1131 | **826** (731 to 848) |
| 12.6.1 | 744 | **702** (684 to 725) | 469 | **553** (532 to 576) | Safari | 1307 | **909** (834 to 929) |
| 12.0.1 | 968 | **709** (655 to 714) | 603 | **538** (450 to 625) | Safari | 1246 | **869** (782 to 872), four starts |

The first starts of 27.0 and of Terminal and Disk Utility in 12.6.1 weren't quite first ones: these systems had been opened before with the same disk.
In macOS 12 Disk Utility's window is there at once, but its list of disks only after 5 to 8 s. The other times are not affected by that.

Web Browser on 27.3.1 needed 2988 before, with the key store's old pause, Safari on 13.6 3142 and Terminal on 12.6.1 5642 to 6480.
