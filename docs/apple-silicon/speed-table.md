# How fast every version starts

One place for the figures of every macOS version on Apple silicon. All on the owner's M5 Max (macOS 26.7.2), mains power, experiments session, one VM at a time. "–" is a gap, not a zero. Each figure's round is described in the document named under its table.

## Recovery

First command: from the program's start to the answer of the first command, in the small system (Apple's RAM disk, no window). Apps: from the click to the first real picture on the Mac. Milliseconds, middle of the starts (lowest to highest).

| macOS | First command | Terminal, fresh disk | Terminal, later | Disk Utility, later | Browser, later |
|---|---|---|---|---|---|
| 27.3.1 | 220 | 2190 | **1058** (1022 to 1071) | 752 (747 to 774) | 696 (679 to 706) |
| 27.0 | 215 | 1463, not quite a first start | 1176 (1150 to 1223) | 897 (842 to 913) | 899 (895 to 916) |
| 26.6.2 | 357 | 2891 | **1069** (1066 to 1072) | 675 (649 to 773) | 729 (696 to 746) |
| 26.0 | 322 | 2800 | 1608 (1546 to 1623) | 778 (751 to 798) | 874 (859 to 881) |
| 15.6.1 | 310 | 1709 | **753** (723 to 785) | 567 (541 to 637) | 765 (753 to 864) |
| 15.0 | 285 | 2018 | 859 (758 to 875) | 686 (600 to 729) | 956 (864 to 974) |
| 14.6.1 | 138 | 1757 | **817** (809 to 856) | 579 (555 to 712) | 886 (865 to 996) |
| 14.0 | 136 | 1664 | 820 (771 to 837) | 653 (609 to 674) | 813 (809 to 910) |
| 13.6 | 137 | 1396 | **735** (665 to 767) | 476 (470 to 482) | 783 (690 to 796) |
| 13.0 | 161 | 1384 | 739 (649 to 758) | 591 (496 to 613) | 826 (731 to 848) |
| 12.6.1 | 140 | 744, not quite a first start | **690** (637 to 714) | 525 (447 to 542) | 820 (815 to 920) |
| 12.0.1 | 128 | 968 | 709 (655 to 714) | 538 (450 to 625) | 869 (782 to 872) |
| 11.7.11 | – | 1596 | 1041 (1024 to 1061) | 672 (665 to 684) | 1596 (1586 to 1610) |
| 11.6 | 143 | – | 2436 to 2616, older build | – | – |
| 11.3 | 112 to 122 | – | 1031, one start | 625, one start | 1516, one start |
| 11.2.3 | 143 | 3091, older build | 2441, older build, one start | – | – |
| 11.1 | 141 | – | 2274 to 2305, older build | – | – |
| 11.0.1 | 140 | – | 1019 (945 to 1022) | 689, one start | 1594, one start |

- Bold: with translated sandbox rules (0.0.42 and later), 27.3.1 seven starts, the others five ([kept.md](kept.md)). The rest of 12 to 27 is from 0.0.40, five starts ([measured.md](measured.md)). A first start of 27.3.1 with 0.0.45 took 3734 ms, 27.0 2726, 26.0 2770, 15.0 1440, 14.0 1310, 13.0 1196, 12.0.1 1144 ([window-tests.md](window-tests.md)).
- Load of the Mac: 2 to 5 for the first command and 0.0.40, 3 to 7 for the bold ones, of 18 processors.
- 11.0.1: four starts with the A12Z's registers answered inside the VM. "Older build": before that change. 11.7.11: Boot Test 0.0.60's program, five starts each after a first one, load 4 to 6, pictures looked at.

## All of macOS

From the VM's start, with a user who had logged in before. Seconds, middle of the starts (lowest to highest).

| macOS | First command | Dock | Finder | Desktop's first full picture | Terminal, from the click | Terminal without a desktop | Load |
|---|---|---|---|---|---|---|---|
| 27.3.1 since 28 December, eight processors, agent in Apple's folder, no clock wait, 8 starts | **1.0** | **3.8** | 4.4 | **5.8** first picture, 6.3 whole | – | **3.1** (3.0 to 3.1, 5 starts) | 6 to 8 |
| 27.3.1 before, 8 starts | 2.0 | 5.4 | – | 7.4, or 6.6 with the card's compiled programs kept | – | – | 4 to 6 |
| 26.6.2, 6 starts | **0.94** since 29 December, 2.2 before | 4.2 | 5.1 | 7.7 (6.3 to 8.8) | – | – | 4.7 to 7.0 |
| 15.6.1, 5 starts | **0.88** since 29 December, 2.4 before | 3.7 | 3.8 | 5.8 (5.1 to 6.3) | – | – | 4.7 to 8.5 |
| 14.6.1, 5 starts | **0.80** since 29 December, 2.3 before | 3.2 | 3.6 | 6.0 (5.6 to 6.3) | – | – | 5.2 to 6.4 |
| 13.6, 5 starts | **0.63** since 29 December, 2.7 before | 3.1 | 3.2 | 5.3 (5.1 to 8.1) | – | – | 3.0 to 3.6 |
| 12.6.1, 5 starts | 0.64 | 2.6 | 2.7 | 4.3 (4.3 to 4.8) | – | – | 5.2 to 6.7 |
| 11.7.11, 5 starts | 1.1 | 2.8 | 2.9 | **3.0** (2.9 to 3.7) | – | – | 7 to 8.5 |

- Four processors, 8 GB, nothing trimmed, from [full-macos.md](full-macos.md). The first command since 29 December: the agent's file lies in Apple's folder, which launchd doesn't hold back, three starts each, load 2.7 to 3.6. The other columns are from before that. 11.7.11 ran with the engine of 29 December, the versions from 12.6.1 to 26.6.2 with that of 28 December. A start on a fresh disk hasn't been timed apart in any version.
- In about one start of four of 27.3.1 the Apple logo stays several seconds longer (see [broken.md](broken.md)).

## One app of the full 27.3.1 on Recovery's start

From the click to the first real picture on the Mac, in seconds, five starts each on 29 December, middle (lowest to highest), six processors, as an ordinary user with a session. How: [full/in-recovery](../../arm64-boot-test/full/in-recovery/README.md).

| App | macOS's folders ready on a small disk, load 2 to 5 | Folders laid out by a script at each start, load 5 to 9 | The app's own part, from its start to its window |
|---|---|---|---|
| Notes | **2.67** (2.65 to 2.74) | 3.05 (3.00 to 3.13) | 0.94 to 1.02 |
| Calculator | **2.78** (2.69 to 2.96) | 3.24 (3.17 to 3.27) | 1.02 to 1.21 |
| Terminal | **2.96** (2.93 to 3.19) | 3.37 (3.30 to 3.43) | 1.22 to 1.31 |

With the graphics card's compiled programs kept from the start before, as the app does it (the table's starts threw them away): Calculator 2.68 s (2.67 to 2.74), Terminal 2.88 (2.74 to 2.98), Notes 2.68 (2.57 to 2.77), five starts each, load 6 to 10 from other work.

As root and without a session these three took 2.2 to 2.9 s, but 9 of the 45 small jobs failed. With the session all 45 pass. On the ready disk 44 of 45 passed in one go and Script Editor on its second try. The two columns weren't measured in turns, and the load differed.

## Intel versions, on the same Mac

Our own processor engine runs them, 4 processors, HFS+ disk, 29 December 2026. From the VM's start, seconds. "Later" starts reuse what the engine translated before.

### All of macOS

| macOS | First command | Dock | Terminal with a shell, first proper start | Terminal, later | Load |
|---|---|---|---|---|---|
| 10.15.7, the two newest engines (-anywhere10 and -11), four rounds | 1.8 to 3.7 | – | – | **6.1 to 7.6**, five starts; **5.2 to 6.0 with eight processors**, four starts | 3 to 5 |
| 10.15.7, engine of 11:15 (-anywhere7), addresses drawn once per start, nothing else of ours running | 2.5 to 2.8 | – | 8.4 | **6.8**, one start; **5.5 with eight processors** | 6 to 7 |
| the same without the services for Apple Accounts, phones, Siri and search, a try | 2.8 | – | – | 6.5; 5.6 with eight processors. Hardly a gain, so they stay | 7 |
| 10.15.7, engine of 10:20 (-anywhere3), random addresses | – | – | 8.3 | 6.3, one start, another VM beside it | 5 |
| 10.15.7, engine of 10:05 (-anywhere2), macOS's own random addresses for each program | 2.7 | – | 8.2 | **6.6**, one start | 4 to 6 |
| the same with addresses drawn once per start | 2.5 | – | 8.4 | 7.4, one start | 4 to 6 |
| 10.15.7, engine of 09:00 (-dense2) | 2.0 | – | 8.1 | **6.7**, one start; 5.9 with eight processors | 3 to 5 |
| 10.15.7, engine before | 3.0 to 3.8 | – | 9.0 to 9.3 | 7.6 to 8.2, 5 starts; 5.8 and 5.9 with eight processors | 2.5 to 5 |
| 10.15.7 with 85 services off, a try | 2.0 to 2.6 | – | – | 5.3 to 5.5; **4.8 with eight processors**. A message about Apple Accounts comes up, so that's not a default | 3 to 5 |
| 10.8.5 | 2.9 | 4.0 and 4.3 | 8.6 | 4.5 and 4.8 | 9 to 14 |
| 10.7.5 | 3.3 and 3.5 | 4.4 and 4.8 | 9.0 | 4.6 and 5.1 | 7 to 14 |

### Recovery

Terminal alone, from the VM's start, 4 processors, with a cache of the system's libraries made once in the VM. Three starts each: the first, then the later two, which reuse translations. The shell answers before the window is seen. The window's time is the first change of the picture that can be it, since pictures at 5 and 10 s were looked at and changes in between are only counted.

| macOS | Terminal's shell, first start | later | Its window is seen, later starts |
|---|---|---|---|
| 10.15.7 | 7.1 | **1.9, 1.9 and 2.0**, from start 4 on | 2.0 to 2.3 |
| 10.14.6 | – | **3.3 to 3.4** | 6.4 to 7.2, engine before |
| 10.13.6 | 6.1 | **2.5 to 2.7** | – |
| 10.12.6 | 13.2 | **3.0 and 3.4** | – |
| 10.11.6 | 6.5 | **2.9 and 3.3** | 6.2 to 6.4, engine before |
| 10.10.5 | 4.2 | **1.9 and 2.4** | 3.1, engine before |
| 10.9.5 | 2.7 | **1.8 and 2.0** | 2.3 to 2.8, engine before |
| 10.8.5 | 2.2 | **1.4 and 1.6** | 2.8 to 3.1, engine before |
| 10.7.5 | 3.3 | **2.5 and 2.7** | 3.9 to 4.1, engine before |

- Load 3.5 to 5; 10.7.5 to 10.12.6 again on 29 December, 13:50, with the engine -anywhere11, load 2 to 3 and no other VM. Another VM beside them costs these versions a lot: with one, the engine before it (-anywhere10) took 4.4 to 4.8 s for 10.12.6 and 3.6 to 4.2 for 10.9.5. For 10.13.6 to 10.15.7 the time is when Terminal's window exists, for the older ones when its shell answers.
- 10.12.6 and 10.11.6, 29 December, load 4 to 6: 3.0 to 3.5 s of 10.12.6 and 1 to 3 s of 10.11.6 are one kind of wait. When a program of an ordinary user looks up a path, the kernel asks `opendirectoryd` about groups, and each time half a second ran out. The system's own programs, which run as root, never waited. The engine takes that wait out of the kernel since the evening (-anywhere10): 10.12.6 went from 10.5 to 3.0 s. Slowing down programs in the background, which macOS does and which we suspected first, changes nothing.
- 10.13.6 and 10.14.6, 29 December: starts 4 to 6 with the kernel file and the font list that 10.15.7 had first.
- What took 10.15.7 from 4.1 to 1.9 s, and the older ones along with it (engine -anywhere7, load 5 to 6, nothing else of ours running): the kernel file already holds the drivers that such a start loads, and Apple's font service gets a list that was made once, instead of making one at each start. The first start makes the kernel file. In 10.15.7 start 3 makes the list, 2 minutes once.
- In 10.7.5 to 10.10.5 Apple's window server showed nothing for its first 3 s, until the program that Apple starts first tells it to begin. A small program of ours does that now. Before that, Terminal waited for the sound server, to make itself a bell.
- 10.11.6 keeps the boot's progress bar on the screen, below Terminal's window.
- 10.13.6 took 12.2 s before: its window server waits until no driver is busy, and two drivers of parts that the VM doesn't have kept it for 5 s. They stay out now. 10.11.6 waits the same way, 1.5 to 2 s, not cured yet.

## What's missing, and what it costs

- Terminal from the click in all of macOS: no version yet. Terminal alone without a desktop: only 27.3.1 ([how](full-macos.md#one-app-without-the-desktop)). The other versions need their disks again.
- The fresh start of all of macOS: needs each version's disk, 11.5 to 26 GB from Apple a version. Taken along whenever a disk is made anyway, never fetched for this alone.
- 11.7.11's first command in Recovery, and five starts each for the versions with one: minutes each, their disks are there.
