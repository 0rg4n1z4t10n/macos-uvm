# 9. Making applications work: tools, browsers, Xcode

From 23 December 20:00 UTC on. The rule: note for each application what had to be added to the smallest base.

## Developer tools

Recovery has bash, curl, tar, jq, Perl without many modules, and no git, gzip, Python or compiler. Each tool became a layer with a test that runs in the VM. After four sessions **ten passed fully** (25 December 14:46):

| Tool | Checks | Disk | What it needed beyond itself |
|---|---|---|---|
| Git and Git LFS | 12 of 12 | 116 MB | nothing |
| Basic commands of our own build | 21 of 21 | 5 MB | nothing |
| C and C++ (zig's clang) | 14 of 14 | 359 MB | nothing; no Apple SDK |
| Python, uv | 14 of 14 | 115 MB | a pointer to the certificates |
| Rust, Cargo | 9 of 9 | 530 MB | the C layer as its linker |
| CMake, Ninja | 10 of 10 | 145 MB | the C layer |
| Go | 9 of 9 | 265 MB | two settings, so that it checks certificates itself |
| Node.js, npm | 9 of 9 | 236 MB | see below |
| Ruby | 11 of 11 | 71 MB | the basic commands, the C layer |
| Homebrew | 9 of 9 | 67 MB | its own Ruby, a writable `/usr/local`, a library (`libffi`) |

The fifth session, 26 December: **Java 8 of 8** (its missing text part is one of ours now), **CocoaPods 5 of 5, MacPorts 6 of 6, VS Code's command line 4 of 4**. Playwright's Chromium and Firefox open a page, click a button and take a picture; Chrome runs a page's script. fastlane is made and starts, 1 of 5: it asks for `xcode-select`. Playwright's WebKit waits for ever, and Mozilla's own Firefox is ended within a second. Both are open.

**Two faults that say something about macOS:**

- **npm crashed, node didn't.** npm sets its title in the process list first, and Apple's library ends any program that does so outside a security session. Apple's `launchd` gives every program one; our process 1 didn't. It was worked around in Node first.
- **Chromium ended without a word.** It reads macOS's version first thing, and only process 1 may set that, once. Ours hadn't.
- **The cure for both** is two or three system calls in our own process 1 and agent, for every VM. Seen on a Mac on 26 December (51900139653), not yet in a release. Browsers also ask for the register of running apps, which is a layer (`apps`) for those who need it.
- **Go and uv refused every server** with error -26276. They ask macOS whether to trust a certificate, and that service isn't running. Programs with their own list of certificates were fine.

**Docker, Podman and the Android emulator can't run in the VM.** They need a VM inside the VM; our VMM hides that ability on Intel, and Apple allows it for Linux guests only. The way out is a small Linux VM beside the macOS one. Written up, not built.

## Xcode and the iPhone simulator, inside recovery

The question on the first evening: can recovery compile and test an iOS app, or does that need a full macOS? **Nothing so far has needed full macOS.** What was missing were files and service definitions.

| When | Milestone | Time |
|---|---|---|
| 24 Dec 01:56 | The simulated iPhone shows its home screen | 11 to 18 min |
| 25 Dec 04:12 | An app and its tests are built, **4 of 4 unit tests pass** | 111 s, 87 s |
| 25 Dec 13:12 | The same as a normal user, 240 of iOS's 360 services left out | tests 457 s beside a busy phone |
| 25 Dec 14:12 | **The UI test passes**: the app starts, is tapped and read (`793.log`) | 338 s, 215 of them the test itself |
| | An app for a real iPhone is built, unsigned | 57 s |
| 26 Dec | The same from layers made by their recipes, in two new VMs (`808.log`, `809.log`) | phone up after 227 s, unit tests 141 s, UI test 144 s; about 13 min in all from a new VM |

Three layers: macOS's full library cache, Xcode with its SDKs, and iOS itself. They are lists of the Mac's own files, so nothing is copied but the phone's data.

![The simulated iPhone inside recovery on 24 December, its widgets still empty](../pictures/02-iphone-first-home-screen.png)

*The simulated iPhone inside recovery on 24 December, its widgets still empty*

![The same on 25 December, started by a normal user: everything is drawn](../pictures/03-iphone-with-widgets.png)

*The same on 25 December, started by a normal user: everything is drawn*

**What went wrong, and why:**

| What we saw | Cause |
|---|---|
| A white screen | One missing framework (`OpenCL`) |
| Unit tests waited for ever | One folder had the wrong mode; Xcode's helper then never starts |
| 750 s lost in one start | The VM's sound service aborted for want of one component, and iOS retried for ever |
| 21 ms for each small disk read, 1,391 in the first minute | A setting that speeds up the start (answer small reads at once) stops a processor when the Mac's disk is slow. Reads now run side by side in a patch |
| 270 calls a second to nowhere | Three of the iOS services we had switched off have clients that never give up |
| The UI test: "Timed out while loading Accessibility" | A simulator run by root asks a service "as mobile", and in root's simulator that service asks itself, until it times out. As a normal user this is gone |
| No app could be installed | Our own doing: among the iOS services we left out was one that the simulator's helper waits for without a limit. It stays on now |
| The UI test since then: "Timed out waiting for AX loaded notification" | The phone was still busy with its start. The scripts wait until the processors are calm |
| macOS's libraries as a layer: programs still got recovery's | The kernel keeps the first library cache until process 1 tells it to forget it. With that, an iPhone app builds in 166 s |
| A smaller library cache: no sign of life | It belonged to the Mac's normal user, and the kernel wants root. It said so only with its messages switched on. Two of Xcode's tools still end with that cache, so it isn't in use |

"Too slow" explained every symptom of the UI test and was believed for a day. Asking each waiting program what it waits for gave the answers, one after the other.

**Why the phone takes 7 to 21 minutes here:** a profile showed 37 % of the processors' time in setting a timer and 31 % in first uses of memory. Both are stops of the VM, which are dear only because GitHub's Mac is a VM itself. On a real Mac it should be far faster. That is an estimate; nobody has measured it.

**What doesn't work:** packages can't be downloaded while Xcode is in the VM, probably because Apple's name service takes over the lookups. A fix is written, not tested. Apps that need Metal can't be tested on Intel, as that VM has no graphics card. Nothing that needs an Apple account was tried.

## Windowed apps

They need a window server and a screen: see chapters [11](11-apple-silicon.md) and [14](14-safari.md).

Sources: `docs/apps.md` and `docs/nested-vms.md` on `claude/project-thread-apw05t`, `recovery-xcode/README.md` on `claude/recovery-xcode-uhz9gc`.
