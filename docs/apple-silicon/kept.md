# What a start leaves for the next one

The first start of an app in the VM leaves two files on the Mac, and the Mac's own Metal leaves a third. All later VMs use them. On the owner's M5 Max they bring Terminal's first picture from 4.2 s to 2.25 s
after the click ([measured.md](measured.md)). Boot test 0.0.33 keeps macOS's list of installed apps too, another 0.11 s. With `UVM_KEEP_SETTINGS=1` an app leaves two more, its own settings, after its first and its second start.

| In `kept/` | What it is | Made by | Used |
|---|---|---|---|
| `this-mac/` | Graphics programs that the Mac's graphics card can run, compiled from what the guest sends | Metal on the Mac, at any time (`MTLSetShaderCachePath`) | By Metal, in the process that runs the VM |
| `graphics-APP-HASH` | Metal's own files (`com.apple.metal`) and macOS's list of installed apps (`com.apple.LaunchServices.dv`, both of its files) from the guest's cache folders, as a tar file, 5.4 MB | The guest, 4 s after the first picture | Unpacked in the guest right after our agent's first answer, before the window server starts |
| `ahead-APP-HASH` | Which parts of macOS's own files were in the guest's memory at the first picture: paths, offsets and lengths, 230 KB | `uvm-ahead list` | `uvm-ahead read` has the kernel read them (`F_RDADVISE`), beside launchd: about 400 MB. Until 0.0.43 it read them itself, see "Reading ahead without a copy" |
| `own-1-APP-HASH`, `own-2-APP-HASH`, only with `UVM_KEEP_SETTINGS=1` | The guest's settings folder as a tar file, 60 to 90 KB | The app in the guest, taken 4 s after the first picture of its first and of its second start, and only if nobody has clicked, typed or chosen anything there yet | Unpacked in the guest before the app opens. The second takes the place of the first |

## Why

- **The same graphics programs were compiled twice at every start.** The guest's `/private/var` is empty each time, so its window server, its icon service and the app each start Apple's compiler. Then the Mac
  compiles what comes out for the real card. The guest's window server waits for that (`kern_SwapWait`), 0.35 s once before its first picture and once more for the first window, and every program that asks it something waits too.
- **The first look at each page waits for the disk,** about 5000 times in a start of Terminal. Meanwhile launchd runs small programs one after the other, and three of four processors have nothing to do.
- **An app's first start can do more than all later ones.** Terminal imports its profiles and builds its Settings window unseen, 0.4 s, at its first and second start only. Each VM's start is the first
  ([decisions.md](decisions.md), 0.0.37). See "An app's own settings" below for why this is off all the same.

## What is made for one app

Nothing here goes by an app's name. The files of `graphics` and `ahead` are per app only because each app leaves its own, and any app that the boot test can open gets them by itself.
Since 0.0.40 an app that never ran here before starts with the files of the app that was kept last, and leaves its own afterwards. Most of what they hold is the same for all apps: the window server's drawing, macOS's own services and
libraries. Milliseconds from the click to the first real picture, 27.3.1, the middle of five very first starts each:

| | with nothing, as until 0.0.39 | with another app's files | its later starts |
|---|---|---|---|
| Terminal | 1787 (1765 to 2155) | **1092** (1075 to 1175) | 1072 |
| Web Browser | 1119 (1089 to 1448) | **779** (773 to 784) | 803 |
| Disk Utility | 1198 (1151 to 1590) | **800** (785 to 843) | 804 |
| Startup Disk | 1047 (1029 to 3221) | **711** (706 to 751) | 737 |

Only the very first app of all still starts with nothing.

What does go by a name, all in `src/main.m`: the list of apps in the menu with their paths, the copy of the Mac's Calculator, and three things for the full system's Safari, which doesn't belong into recovery: its disks, no sound service, and no word that this is recovery.

## An app's own settings

Until 0.0.39 this was made for Terminal by name. Since 0.0.40 it has a form for any app, without a list of names. Milliseconds from the click to the first real picture on 27.3.1, the middle of five starts each, in turns:

| | without | with the settings folder | with the app's whole library |
|---|---|---|---|
| Terminal | 1064 (1059 to 1157) | **757** (753 to 794) | 766 (747 to 770) |
| Web Browser | 778 (771 to 794) | 776 (770 to 793) | 748 (728 to 753) |
| Disk Utility | 791 (774 to 800) | 800 (776 to 878) | 789 (784 to 791) |
| Startup Disk | 720 (696 to 726) | 704 (691 to 713) | 711 (705 to 723) |
| RepairAssistant | 715 (685 to 723) | 728 (685 to 747) | 708 (671 to 740) |

Terminal gains on the older versions too: 114 to 450 ms on every one, the most on 26.0 (1498 to 1048) and 26.6.2 (1101 to 684), the least on 15.0 (748 to 634) and 12.6.1 (670 to 515).
The others don't do anything special at a first start, so there is nothing to save. Web Browser saves 30 ms if its sandbox is there already. That isn't used: Safari's sandbox on 13 to 15 holds more than macOS's own `tar` can read back, and half a
sandbox is worse than none. So only one app gains, and it stays off.

## What it isn't

- **No state of a VM.** Nothing of what ran in it is in these files, only programs compiled from Apple's own code, and a list of places in Apple's files. The settings are the
  exception: they are what the app itself writes before anyone has touched it.
- **No VM can change a kept file.** The guest gets a copy. The files are made once, by the first start of that app, and stay until something they depend on changes.
- **`this-mac` is the exception:** Metal adds to it whenever a guest draws in a new way. Its entries are found by a checksum of what was compiled, and only Metal on the Mac writes them.
- **One thing to know for runners:** the first start's files go to later VMs. For VMs that must not trust each other the first start has to be a clean one, such as at the end of building an image. The boot test takes the
  first start of each app that you open.

## Translated sandbox rules (since 0.0.42)

macOS keeps the rules of each service's sandbox as text and translates that at every start of the service, 10 ms each, 25 for the window server, about 20 services in the start of an app. The system disk names our library
(`guest/rules.c`) where macOS loads its translator. The first start leaves each result, with the service's name and all parameters, and later ones hand the same bytes to the kernel. A service that asks for anything else gets Apple's translator. It also
keeps what macOS itself stores for an app in a sandbox (its container, without the app's own files) and for WebKit's helper.

| Click to first real picture, ms | rounds | Terminal | Disk Utility | Browser | Startup Disk |
|---|---|---|---|---|---|
| 27.3.1, without | 7 | 1110 (1102 to 1131) | 825 (815 to 853) | 813 (800 to 840) | 768 (749 to 815) |
| 27.3.1, with | 7 | **1058** (1022 to 1071) | **752** (747 to 774) | **696** (679 to 706) | **670** (645 to 701) |
| 26.6.2, without | 5 | 1108 (1102 to 1116) | 717 (715 to 744) | 853 (837 to 883) | |
| 26.6.2, with | 5 | **1069** (1066 to 1072) | **675** (649 to 773) | **729** (696 to 746) | |
| 15.6.1, without | 5 | 846 (765 to 855) | 608 (598 to 719) | 894 (812 to 908) | |
| 15.6.1, with | 5 | **753** (723 to 785) | **567** (541 to 637) | **765** (753 to 864) | |
| 14.6.1, without | 5 | 856 (799 to 892) | 718 (697 to 731) | 988 (899 to 1043) | |
| 14.6.1, with | 5 | **817** (809 to 856) | **579** (555 to 712) | **886** (865 to 996) | |
| 13.6, without | 5 | 784 (735 to 822) | 635 (632 to 647) | 782 (704 to 900) | |
| 13.6, with | 5 | **735** (665 to 767) | **476** (470 to 482) | 783 (690 to 796) | |
| 12.6.1, without | 5 | 719 (653 to 732) | 560 (558 to 564) | 940 (852 to 949) | |
| 12.6.1, with | 5 | **690** (637 to 714) | **525** (447 to 542) | **820** (815 to 920) | |

The owner's M5 Max, 27 December 2026, an experiments session, mains power (its power mode can't be read), load 3 for 27.3.1 and 3 to 7 for the others, both kinds in turns, one VM at a time. The ranges overlap on 12 to 15. Every middle is lower with the rules but Safari's on 13.6, which stays the same.

**Is it safe between VMs?** A result is a function of Apple's own files and of what the service asks for. Two sets of VMs that had nothing in common left the same 24 results for 27.3.1, byte for byte, and later starts added none. A kept result is never replaced, it lies on a read-only disk, and results are
taken only from the start of one of Apple's own apps that no person has touched. "One thing to know for runners" above holds here as well.

**When they're taken:** at an app's first real picture and 1 and 4 s after it, until somebody clicks, scrolls, presses a key or chooses from a menu, and at every start in which macOS had to translate something anew. The VM's next disk of ours holds them, so that start takes about 0.1 s longer once. 0.0.42 took them only 4 s
after the picture of an app's first start, so whoever used the app at once never got them (journey note 40). The file has an end at 4 MB; 27.3.1's services and five apps need 90 KB. Tested on Linux with a click in the first seconds (`test/test_take.c`) and on the owner's Mac with a key 0.3 s after the picture.

**Off:** `UVM_RULES=0`, or `UVM_VMM_SECURE=1`. The system disk is made anew then, with the library cache exactly as Apple made it, and again on the way back, about 20 s each. `UVM_KEEP=0` leaves the disk and has Apple's translator do all the work.

## When they're made anew

The names hold a checksum of the Mac's macOS build, the recipe of the VM's system disk and, for `graphics`, of the card's settings. A new version of any of them leads to new files. Old ones stay until Remove Files.

## Off

`UVM_KEEP=0` makes and uses none of them, and `UVM_VMM_SECURE=1` includes that. An app's settings are only kept with `UVM_KEEP_SETTINGS=1`. The compatible start will do without.

## What shows with the card in our own process

Everything we looked at, since 0.0.36 also what lies softly behind a window or a pane ([decisions.md](decisions.md), 0.0.36). From 0.0.31 to 0.0.35 it didn't. WebGL needs the full system's libraries, so only Safari can have it.

## Reading ahead without a copy

Since 0.0.44 `uvm-ahead` no longer reads the 400 MB into its own memory only to throw them away. It names each part to the kernel (`fcntl` with `F_RDADVISE`), which reads it into its own memory and copies nothing. Samples had shown that between 0.1 and 0.34 s after the click no processor of the VM was idle, and that `uvm-ahead` was the busiest program then, with 158 ms of work in the kernel.

27 December 2026, the owner's M5 Max, mains power, power mode not readable, load 5 to 8 of 18 processors, no kept sandbox rules, in turns. Milliseconds from the click to the first real picture: middle (lowest, highest).

| | Before | Now | Starts each |
|---|---|---|---|
| Disk Utility, 27.3.1 | 877 (847, 901) | 852 (831, 905) | 18 |
| Web Browser, 27.3.1 | 841 (823, 884) | 839 (815, 880) | 18 |
| Terminal, 27.3.1 | 1180 (1149, 1269) | 1170 (1122, 1180) | 10 |
| Terminal, 13.6 | 752 (689, 787) | 696 (653, 739) | 10 |

An earlier turn of 8 starts gave 860 against 878 for Disk Utility and 843 against 869 for Web Browser. The kept lists stay as they are.

## Tried and left out

- **Reading ahead only the pages that were used** (the mark `MINCORE_REFERENCED` in place of all pages in memory): the list shrinks from 408 to 254 MB, and the starts get longer, 863 against 850 ms for Web Browser and 887 against 863 for Disk Utility, 8 each. So the mark leaves out pages that a start needs.

- **Icons** (`com.apple.iconservices`), kept the same way: nothing measurable on top, also not after the app starts early (1149 against 1135 ms, 8 starts each in turns, 0.0.34), though Terminal waits 36 ms for its icon. The list of apps was in this line too until 0.0.33: we had kept one of its two files, and the app started so late that the list was done by then.
- **Having Terminal's icon drawn before Terminal asks:** the icon service has only a placeholder that early.
- **macOS's disk mapped into the guest's memory** (`ROOT=memory`): launchd is 0.08 s faster and Terminal 0.2 s slower.
- **One, two or four readers** for the list: no difference, so the way through the disk is the limit, not the processors.
- **WebKit's own translated rules** (`CompiledSandbox`): the file is kept, but WebKit makes it anew, since its folder's protection mark is lost on the way. With the mark put back WebKit takes the file, and the start is no shorter (712 against 708 ms, 9 starts each in turns, 27.3.1).
- **A screen of 120, 240 or 480 pictures a second** instead of 60: macOS takes it, the starts stay the same or get up to 20 ms longer.

Since 0.0.44 the log says whether the kept sandbox rules were there: a line on the app's own ("graphics-web-browser-... has that app's own sandbox rules from an earlier start") and one on those of macOS's services, once the first picture is there. Before, one had to guess it from the start time.
