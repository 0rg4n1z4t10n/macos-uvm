# Open questions

What nobody has explained, checked or measured, as of 30 December 2026, 03:30 UTC. Work on Intel Macs has stood still since the evening of the 26th, so its rows are as they were.

## Unexplained

| Question | What is known |
|---|---|
| What wears GitHub's Macs out when VMs start? | Most fall silent at the 15th to 20th VM, whatever it does (152 Macs counted). Likely something that each virtual processor uses up in Anka, below what we can see. One VM whose processors were kept got through 200 rounds on one Mac, so new processors are what costs. A design for guest after guest in one process runs on Linux, 100 in a row, with one fault open: a hang at `SIGQUIT` during heavy writing |
| Six page-fault crashes of the kernel at the start | Rare, on GitHub's Macs. The crash we found in Apple's source fits none of them |
| Starts that print nothing | Two or three seen in all. The tool starts once more after 30 s |
| Why did 1,024 disk buffers slow process 1 down? | 3.5 s against 2.1; 2,048 is fine |
| One start of 6.43 s with 2 MB pages | First blamed on a busy disk, then on memory. Not repeated |
| Why is `launchd` slow with macOS's full library cache? | 8.7 s, once 27.8, against 1.5 to 1.8 |
| Process 1's half second when the kernel is kept ready | 0.15 s of it is the VMM's; the rest may be chance |
| Why did a new mapping for the framebuffer not work? | Apple's hypervisor says it's fine, the VM stops all the same. Worked around |
| Why doesn't the window server bring the guest's menu bar to the screen? | It should, by a bit in the window's style. Worked around in the program itself |
| The logo that stays in 27.3.1 | In about a quarter of the starts 14 to 22 s, waiting for a job on the graphics card. The same job holds up single apps when its program is compiled anew, so there is a place to look |
| Why isn't the seal of 11.7.11's volume Apple's? | Every sum, size, owner and mark in Apple's four lists fits; the total doesn't. For 11.3 the same way gives Apple's |
| 10.14.6's Recovery doesn't end by `shutdown` | One use of the disk's top folder too many. Parked after five tries |
| 11.7.11's Recovery panics now and then, "Spinlock timeout" | 3 of about 12 starts with four processors and heavy disk work. Most likely a processor waits in our program for the Mac's disk |
| Why does a VM grow to 14 GB when it was given 8? | After about a hundred apps. The tests take a new one after 40 |
| A scrambled window in 27.3.1 | 2 of about 45 starts, then 0 of 12 |
| Why did our test program never meet the fault in `libdispatch`? | 200,000 rounds without it; the window server meets it within seconds |
| What did m1n1 read on an Apple silicon Mac? | Both of the two keys, on some Mac. The M5's controller under macOS knows neither ([chapter 17](chapters/17-intel-on-apple-silicon.md#the-two-keys)) |
| Safari on 12.0.1 shows no page; Return does nothing in 13.6's | Recovery systems on Apple silicon. For 13.6 a library that recovery lacks is part of it |
| The arrow keys that stopped for a while in Terminal | Seen once, 26 December |
| Two counts of release 0.0.6's checks | 25 passed by the reports, 23 by counting the lines |

## Not measured

- **An Intel Mac that isn't a VM itself.** All Intel figures are from GitHub's Macs. The estimate for a real one is under 1 s.
- **Each change's share of today's start**, in one session, with the tool made for it (`vmm/bench`). Promised for the end.
- **The simulated iPhone on a real Mac**, where most of its 7 to 21 minutes should vanish.
- **Any Apple silicon Mac but one M5 Max.** GitHub's can't start these VMs. Everything in chapters 11 and 14 to 18 is one Mac with macOS 26.7.2.
- **Most app starts outside the sandbox.** The tables of chapter 15 come from sessions. In the app only a few starts were timed, by the owner.
- **Runners and layers with `uvm` on Apple silicon.**
- **The newest things on the Mac:** the cure for stores across two pages (0.0.66), and 11.4's drivers as the default (0.0.67). Of macOS 11, 11.1, 11.2, 11.2.1, 11.2.2, 11.3.1 and 11.4 to 11.7.10 haven't been tried with a graphics card at all, so there it is off.
- **Intel failures from Boot Tests 0.0.62 to 0.0.65** have to be seen again with 0.0.66.
- **What Apple's updates make of whole Intel systems:** 82 builds, by reading. The one tried left the old build in place.
- **Rosetta's changes in 12.6.1 to 26.6.2:** the ten instructions are there, counted; not tried.
- **Why 12.6.1's first command comes 1.6 to 2 s before that of every later full system.** It has no library images to check; whether that is where the time goes wasn't looked at.
- **Start on a slow Mac under 1 s**, the owner's third target. 2 MB pages bring 0.9 to 1.8 s, but aren't safe for every Mac.

## Not finished

- What the owner found in 0.0.26 and isn't cured: [chapter 14](chapters/14-safari.md#what-the-owner-found-in-0026). Window faults come after start speed for now.
- App Store and real iPhone apps in an Apple silicon VM.
- Rosetta's flag AF, always 0 in the VM.
- All of macOS: the first build of each version, `uvm` starting them, a real settings store and one disk in place of changed words for 13.6 and 12.6.1.
- Single apps on Recovery's start: 27.3.1 only; Preview, Chess and Safari don't draw there on the disks that the app makes.
- Intel macOS 11 and later on Apple silicon. Nothing of Intel macOS on Apple silicon is in a release of `uvm`.
- What keeps this work from `master`: [broken.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon/broken.md), the list of all that a change of ours broke.
- Versions before 10.7, down to 10.0: the owner's final goal, with discs that arrive in January. 10.6.8's kernel runs, from Apple's update.
- Pushing an image from Apple silicon.
- An app started from another one, like Web Browser from Terminal, has no Dock icon of its own.
- Downloads of packages while Xcode is in the VM; Playwright's WebKit; Mozilla's own Firefox; fastlane.
- `--secure` and services with the Mac's own files: written and tested in parts, not released. 10.8 to 10.15 by name neither. Shared folders came with 0.0.13.
- Swift programs built on Linux: `uvm` starts on a Mac, no VM has run with them. Until then releases are built on one ([chapter 6](chapters/06-images-and-registry.md#the-package-built-on-linux)).
- 10.4 to 10.6, and the first builds of 10.8 to 10.15: need discs or installers that somebody still has.
- A 2nd, separately installed Intel Mac to compare the hash of the system files with.
- The four edk2 changes: ready; sending them is the owner's step.

## Where our own records disagree

| Topic | One source | The other |
|---|---|---|
| The build's yardstick, Rosetta | 2.5 and 0.7 s (28 December) | 2.98 and 0.80 s in the first table of 29 December, 2.52 to 2.58 and 0.71 later that morning: other work on the Mac |
| Drivers of 11.4 in 11.2.3 | 11 of 11 starts (journey notes) | 10 of 10 with the final two files (`measured.md`): two rounds, both kept |
| 27.3.1's first command | 5.1 to 5.4 s on a fresh disk (the night's reports) | 2.0 s, the middle of 10 later starts with a quiet line |
| `uvm run --rm` on the M5 Max | 0.21 to 0.31 s (release notes) | 0.26 to 0.28 s in the one log that we read |
| Agent's first command in Intel 10.15.7 | 0.53 to 0.66 s (note) | 0.49 to 0.61 s in the second round's log |
| Our kernel against Apple's through firmware | "a little faster" | 43.1, 40.7, 41.9 s against 43.6, 43.6, 60.7: overlapping but for one start |
| Unpacked library cache | 1.3 s (READMEs) | 1.1 to 1.2 s (`122.log`, `119.log`) |
| Disks on virtio | about 0.9 s (README) | within the spread (`052.log`) |
| Keeping the kernel ready | 0.5 s, faster in 5 of 5 (`523.log`) | faster in 3 of 5 (`522.log`), Macs lost |
| Waiting processors use pages ahead | 3 of 3 faster (`500.log`) | 4 of 5 slower (`533.log`) |
| Clean starts with the signature in two parts | 9 and 10 of 10 in early reports | 20 of 20 in the logs at the end |
| Six small kernel cuts | 0.5 s on ordinary Macs | nothing on a quick one |
