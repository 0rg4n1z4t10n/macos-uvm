# 15. From the click to the picture

26 December 22:15 to 27 December 2026, and a last look on the 28th. Boot tests 0.0.28 to 0.0.47 on the owner's M5 Max. The notes with every detail are [numbers 20 to 44 and 53](../notes/). All figures are *reports* of the stream that measured them, unless a row says *log*.

## A figure that was too good

We said that Terminal opens in about 3 seconds. The owner said that it takes far longer, above all after opening our app anew, and asked for the time in front of every line of the log. They were right. Our clock had started with the VM and stopped at the window inside the VM. It left out what we do on the Mac before that, and the last step, the picture on the screen.

Since test 0.0.28 the count goes **from the click to the first real picture on the Mac**, and each step ends where the next begins. The first honest table, 26 December 22:33, *log*, `terminal-three-starts.md`:

| Milliseconds | Right after installing | Again | App opened anew |
|---|---|---|---|
| Making the disks | 24,899 | 1 | 0 |
| The VM up to our agent's first answer | 289 | 178 | 167 |
| `launchd` and the window server | 1,087 | 1,047 | 1,050 |
| The Dock's place, telling the app to start | 277 | 259 | 263 |
| Terminal, up to its first window | 2,120 | 2,252 | 2,066 |
| Its picture on the Mac | 21 | 76 | 164 |
| **From the click to the picture** | **28,910** | **3,895** | **3,789** |

Every app figure from before that evening, in chapters [11](11-apple-silicon.md) and [14](14-safari.md) too, is counted the old way and can't be compared with the ones here.

## A lab on the owner's Mac

Asking somebody to try each idea by hand is slow, and the owner wrote: "I need you to be independent". So the app got a session that its user starts: our programs run in macOS's sandbox for hours that they pick, with one folder to write to, and no way to their files, network, screen or keychain. Before it opens, it tries to break its own limits.

On a GitHub Mac it passed all its checks. On the owner's Mac it refused to open: the Bluetooth address and the serial numbers of the disk and the battery could be read there, which GitHub's virtual Macs don't have. The rules had listed what is forbidden. Now they list what is allowed ([note 23](../notes/apple-silicon-23-a-sandbox-tried-from-inside.md), [24](../notes/apple-silicon-24-four-ways-that-brought-nothing.md)). From 27 December, 01:06, most of this chapter was measured in such sessions, in turns, one start of each kind after the other.

## 3.9 s to 1.15 s in one night

| Test | What changed | Terminal, middle | Before, same round |
|---|---|---|---|
| 0.0.31, 02:09 | Compiled graphics programs are kept, on the Mac and in the VM | 2,630 | 3,966 |
| | and what the last start read is read ahead, 400 MB in 0.14 s | 2,245 | 2,530 |
| 0.0.32, 02:56 | Two calls out of the VM for each signed pointer are left out | 1,681 | 2,342 |
| 0.0.33, 04:17 | Waits removed, the list of apps kept, memory touched ahead by a hidden processor | 1,149 | 1,690 |

**An icon that took a second.** Terminal stood still in the middle of its start and waited for its own icon. The icon service draws with the graphics card, and Apple's compiler ran for it, for the window server and for Terminal at once. A Mac compiles such programs once and keeps them. A VM that starts with empty folders does it every time, and so did the Mac's side for the real card.

**Two calls for each pointer.** One small task of `launchd` took 0.21 s, always the same 0.21. That is work, not waiting. Each page of the libraries' data holds pointers that the processor signs with a program's own key. A VM may not touch the keys, so Apple's kernel for VMs calls out of the VM twice for each pointer. Apple's public framework answers "refused", and the kernel goes on. We had known that since the first test app and had never asked how often. Now the answer stands where the call was, in ten places. Two cures that we had built for the symptom were worth nothing afterwards.

**Half a second that nobody worked in.** Most of what went next was waiting: for `open` to return, for the size of a screen that we know, for tasks that end with "No SEP present on this device". A wait can hide behind another. The kept list of apps had brought nothing the day before and 0.37 s that night, because the step in front of it was gone.

## What every app in a sandbox had paid

Terminal opened in under a second on macOS 15.6.1, and Safari took more than three. It waited for the key store, and that waited for us. In 0.0.17 we had made it answer "nothing stored" after 2.5 seconds, a pause that was surely long enough. It is 50 ms now:

| Milliseconds | Before | After |
|---|---|---|
| Web Browser, 27.3.1 | 2,988 | 839 to 882 |
| Web Browser, 26.6.2 | 3,594 | 944 to 999 |
| Safari, 13.6 | 3,142 | 909 |

It was the largest single cut, it was ours, and it holds for every such app. macOS 12 had a pause of its own: AppKit asked for the color of the Mac's case and waited 5 seconds for a driver that a VM lacks. One entry in the hardware description ends that, 5,642 to 6,480 ms became 633 to 780.

## Not for one app

Kept settings from Terminal's first two starts brought it from 1,234 to 830 ms, for half an hour. Then the owner wrote: "avoid writing too much application-specific optimizations. That's not sustainable when we try a full boot of macOS or 3rd-party applications that we've never seen before." It is off, and the figure we quote went back up.

A form without any app's name exists too, works, and is off as well: only Terminal gains from it. What came out beside it helps an app that nobody has seen: it takes over what the last app left behind, most of which isn't about that app. Web Browser's very first start went from 1.12 to 0.78 s, Terminal's from 1.79 to 1.09.

**The same rules, translated every time.** When a service starts, macOS translates the text of its sandbox rules, 10 to 25 ms each, for twenty programs. The text never changes. A small library of ours keeps the result, and the kernel gets the same bytes either way. It crashed the first service in macOS 26 and older until we read in Apple's published loader source that there are two ways to write down a program's pointers, and that our Linux linker knew neither. Since 0.0.42, middle of seven on 27.3.1:

| Milliseconds | Before | After |
|---|---|---|
| Web Browser | 813 | 696 |
| Startup Disk | 768 | 670 |
| Disk Utility | 825 | 752 |
| Terminal | 1,110 | 1,058 |

It then failed for the owner at once. We had taken the results four seconds after the first picture, from starts that nobody touches, and our scripts never touch anything. The owner did.

## Twelve versions, three apps

At 04:29 the owner set a goal for the rest of the night: Terminal in the recovery of macOS 12 to 27. At 08:36 Terminal, Disk Utility and the browser had opened in all twelve that we test, the oldest and newest of each major version ([chapter 16](16-macos-11-to-27.md) has what they missed). Later starts, middle of five, milliseconds:

| macOS | Terminal | Disk Utility | Browser |
|---|---|---|---|
| 27.3.1 | 1,143 | 861 | 838 |
| 26.6.2 | 1,175 | 727 | 888 |
| 15.6.1 | 861 | 710 | 947 |
| 14.6.1 | 845 | 675 | 968 |
| 13.6 | 743 | 590 | 811 |

![Terminal, Disk Utility and Web Browser of 27.3.1, 27.0, 26.6.2 and 26.0, as the test sees them](../pictures/19-recovery-versions.jpg)

*Terminal, Disk Utility and Web Browser of 27.3.1, 27.0, 26.6.2 and 26.0, as the test sees them*

## Where it stands

| | Middle or range | Where |
|---|---|---|
| Web Browser, 27.3.1 | 0.72 to 0.76 s | in the app, by the owner's hand |
| Terminal, 15.6.1 | 0.80 s | in the app, by the owner's hand |
| Safari with the full system's libraries, 27.3.1 | 1.97 to 1.99 s | 0.0.46, session |
| Calculator, the same way | 1.25 to 1.28 s | 0.0.46, session |

The Mac's power mode counts for more than most of our cuts: the same start took 5.6 s in low power and 3.75 in high power mode.

## What brought nothing

- A screen that claims 120, 240 or 480 pictures a second: the same start within 20 ms.
- WebKit's own kept rules, accepted at last after we found how macOS marks such a folder: 712 ms with, 708 without.
- The list of keyboards, 25 ms of work in each app: 1,056 against 1,050.
- macOS's old logging service, 127 ms of work: 741 against 745.
- The start disk kept in memory: 40 ms in Disk Utility, nothing in the others.
- More processors, or processors that never sleep.

**How much a program works says little about what it costs.** With free processors only what the app's main thread does or waits for counts. That one sentence would have saved us four of the six.

## Speed that broke something, and its cure

- For the kept graphics programs the card had to move into our own process, and there menus lost their see-through look. Apple's framework promised the VM more memory than it then grants; one flag says so. With that flag set truthfully both work, 1,149 against 1,151 ms (0.0.36).
- Full Safari crashed in 0.0.42 for want of a symbol. We had put the Mac's own symbols, macOS 26's, before those of the VM's macOS 27, for an empty button in Calculator. First we "knew" that it was the order in which disks appear, wrote the fix and its test, and only then asked the VM: it was the other way round. The button is empty either way.
- One switch turns every protection on again. It worked for 26 and 27 only until 0.0.44; now for 12.6.1, 13.6, 14.6.1, 15.6.1, 26.6.2 and 27.3.1.

Sources: [measured.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon/measured.md) and [app-time.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon/app-time.md) on the Apple silicon branch.
