# Apple silicon boot: what we chose and why

Every setting, change and choice in [`arm64-boot-test/`](../../arm64-boot-test/README.md), with its reason. **Measured** means
that we ran it under emulation, where times mean nothing. **Measured on a Mac** means that boot test 0.0.5 ran it on an M5 Max
([measured.md](measured.md)). **Expected** means that it still waits for a real Mac.
What stopped the kernel, in order, is in [direct-boot-notes.md](direct-boot-notes.md).

## The route

| Choice | Why | Instead of | State |
|---|---|---|---|
| Our own monitor on Hypervisor.framework | Leaves out Apple's boot ROM and both iBoot stages, estimated at 2 to 3 s | Virtualization.framework, which always runs them | Expected |
| Apple's own VM kernel, unchanged on disk | Matches its drivers and signatures. No kernel of ours to maintain | A trimmed kernel | Loads and reaches launchd (measured) |
| Recovery's RAM disk as root | Small, needs no disk controller, network or volume group | A disk with full macOS | Measured |
| Public hypervisor entitlement only | Works with any signature and no change to the Mac's security | Private entitlements | Entitlement accepted (measured) |
| Only parts of the restore image, by range reads | 333 MB instead of the whole image | A full download | Measured |

## Boot arguments

| Argument | Why | Without it | State |
|---|---|---|---|
| `rd=md0` | Uses the RAM disk as root | It looks for a disk | Measured |
| `-restore` | With `osenvironment`, selects launchd's restore mode, which starts very little | launchd starts more services | Runs (measured), saving expected |
| `-noprogress` | There is no screen | Endless loop in the progress bar | Measured |
| `-nobsdmgroot` | Skips the switch to a second system image | A search for an image that isn't there | Runs (measured), not tested without it |
| `serial=0` in timed boots | Every console character leaves the guest and costs time | Log text adds to the time | Runs (measured), saving expected |
| `serial=3 -v wdt=-1 keepsyms=1` in log boots | Shows where a boot stops | A silent failure | Measured. Never in timed boots |

## Our own first process and its command

| Choice | Why | Instead of | State |
|---|---|---|---|
| `uvm-init` in place of `/sbin/launchd` on the RAM disk | The kernel starts that path as process 1. Ours starts only what a command needs | launchd in restore mode, which starts no service that could answer | Measured |
| Its code hash added to the static trust cache | The kernel runs only code that it trusts. With the hash in the cache, no certificate, setting or kernel change is needed | Switching code signing off | Measured |
| `uvm-init` is an arm64e program | The kernel keeps one mapping of the library cache for each kind of processor code, and Apple's programs are arm64e. With process 1 as plain arm64, the first command made a second mapping: the log of 0.0.7 shows it, and that command took 35 ms where later ones take less than 5. Apple's kernel runs arm64e programs only from Apple, or with their hash in its trust cache, where ours is | Plain arm64, as every other Mac program from outside Apple. Such programs in a layer still pay for the second mapping, once for each VM | Expected. The next report times it |
| Same source as on Intel, `vmm/guest`, at a pinned commit | One guest agent and one protocol for both | A second agent | Measured |
| The answer travels over vsock | Apple's kernel has the driver, and exit codes and output arrive separately | Reading the console, which is slow and mixed with the kernel's log | Measured: Apple's driver starts our device and the command answers |
| The vsock device on PCI, with MSI-X | Apple's driver for it matches PCI only | A device at a fixed address | Measured |
| Our own small PCI host, addresses from Apple's device tree | The kernel's driver has them built in, message interrupts included | Addresses of our choice | Measured under other addresses. Expected with Apple's |

## Changes to the kernel, in memory only

| Change | Why | Cost or risk | State |
|---|---|---|---|
| 19 calls: `hvc #0` to `hvc #1` | The kernel asks for its pointer-authentication keys. The public framework refuses call 0, and the kernel then waits forever | One exit per process switch | Expected. 0.0.5 stopped at the question below. 0.0.6 times it |
| The answer to call `0xc1000001` names a user key other than 0 | XNU doesn't sign a program's pointers when its key is 0 (`jop_key != 0` in `vm_shared_region.c`, `dyld_a_key` in `vm_dyld_pager.c`). We answered 0, so each arm64e program stopped at its first signed pointer (reason 28, 0x105, or status 137), and the start with all protection on failed. With one key set for all, the refused call left some other number there, so it worked | From the source. In boot test 0.0.10 |
| Answer the kernel's question for default keys (`0xc1000001`) with zeros | The kernel asks for them once and stops without an answer. That stopped this mode in 0.0.5 | None known | Expected |
| `KEYS=shared`: remove the wait after each call | Needs no exit at all | All processes share one set of keys. It was the usual way up to 0.0.31, and isn't any more, since it saves nothing now | Measured |
| The calls with the numbers 4 and 5 become `mov x0, xzr`, with `KEYS=shared` 3 too (`KEY_CALLS=all` leaves them in) | They switch to a program's own A keys and back. The public framework has no such keys, so nobody ever honoured these calls here. The kernel makes two for every signed pointer of the library cache, 0.4 ms for each page | None: what a program sees is the same, and `UVM_VMM_SECURE=1` keeps the calls | Measured: Terminal's picture after 1.68 in place of 2.34 s, the first command after 104 in place of 135 ms |
| One hypervisor call after the kernel's last word at a shutdown ("CPU halted") | macOS then asks a power chip that this VM doesn't have, and loops. The call tells our monitor that the guest is off, after its disks are unmounted. On a Mac, `uvm-start` stayed until it was killed | None known: the kernel does nothing after it. If the place isn't found, the monitor powers the VM off 10 s after it was asked to stop | The place is found in a made-up kernel in the test; not run yet |
| All these places are found once, when the kernel is prepared, and kept in `kernel-places.raw` | Searching 82 MB at each start costs time | One more file beside the base | Tested on Linux; the next report shows what it saves |
| Image4's 10 ms wait set to 0 | At each start the driver writes about ten settings and looks every 10 ms whether the write is done. Usually it isn't yet at the first look: up to 100 ms | The driver polls without a pause. Under emulation it needed at most one look per write | Measured. The saving is expected, and the report times both |

### Protection that is off for speed, and how to get it back

The owner's rule from 25 December: speed first, also where that turns protection off, as long as each change can be taken back and is written
down. `uvm-start` has one setting for each. `UVM_VMM_SECURE=1` takes back all of them but `STORAGE_WAIT`, which is no security check, as on Intel, for workloads that need them. What it
costs in time is one line of the next report. Nothing here changes a file of Apple's.

| Setting | As it starts | What that stops protecting | Taken back |
|---|---|---|---|
| `KEYS` | `process` since 0.0.32: return addresses get keys of their own in each process. The A keys stay shared, because the public framework can't tell the kernel's from a program's | A program that can forge a signed A pointer in itself could use it against others. Mostly matters for software that you don't trust | There's no way back to separate A keys with the public framework |
| `KEY_CALLS` | `needed` since 0.0.32: calls that nobody answers are left out | Nothing: the calls had no effect | `all` |
| `SIP` | `off`: `lp-sip0` is 0xfff | System files, protected folders, kernel extensions and the debugger's limits are open to root. Nothing here was measured to need it, so it may become `on` without a cost | `on` |
| `ROOT` | `disk`: one branch in the kernel is skipped | The kernel no longer stops for a root disk that Apple hasn't sealed | `memory`: the kernel stays as it is. It doesn't check a RAM disk either, so this doesn't prove what is on the base. A seal by Apple isn't possible for a disk that we write anew |
| `DRIVER_LIST` | `short` since 0.0.31: a list without USB, Bluetooth and Apple's own keyboards ([driver-list.md](driver-list.md)) | Nothing. Such devices don't work with `short` | `apple` |
| `NONCE_WAIT` | `off`: Image4's 10 ms wait is 0 | Nothing | `on` |
| `PAGE_CHECKS` | `off` since 0.0.33: the kernel no longer compares each page of a signed file with its checksum when the page is first read ([loader.md](loader.md)) | A signed program whose contents were changed on a disk afterwards would run. The base and our layers are read-only for the guest, so this matters for programs that are copied into the VM. A signature that is missing or doesn't belong to the program's own list of checksums still stops it | `on` |
| `MEMORY_AHEAD` | `2048` MB for a VM with windows since 0.0.33: one more processor, unknown to the guest, reads the first pages that the kernel will give out, so the Mac has handed them over by then | Nothing. It reads and never writes, runs only our five instructions, and is gone after 0.2 s. The Mac's memory is taken sooner, and up to 2 GB of it even if the guest wouldn't have needed them | `0` |
| `UVM_TASKS` | `15` since 0.0.33, see below | Nothing found: run by hand in the VM, each of the programs left out says that it has nothing to do here, or only tests itself | `0` |
| `STORAGE_WAIT` | `off` since 0.0.17: the key store goes on after 50 ms (2.5 s until 0.0.39) without a storage that this machine doesn't have. `on` waits for it, as Apple's kernel does | Nothing: keys that need that storage aren't there | Before, only the three apps in a sandbox had it. RepairAssistant then hung on a real Mac, because the list of apps (`lsd`) asks `containermanagerd`, which waits for the key store. With it, all menus answer in 8 ms |

Two things have no setting, because the VM doesn't start without them. Our own programs stand in the kernel's list of trusted code. And the calls for pointer-authentication keys go to our monitor. Code signing itself stays
on: programs outside the list need a valid signature.

Tried and dropped: filling the settings store with Image4's slots before the start. The driver reads them, then writes every one of them
again with new values, so the ten waits stay.

## Memory and device tree

| Setting | Why | State |
|---|---|---|
| Random kernel address in steps of 32 MB | The kernel has no argument for it: the loader does it by placement | Measured |
| Trust cache just below the kernel; tree, arguments and RAM disk above | The kernel stops if the trust cache is higher | Measured |
| `random-seed`, 256 random bytes per boot | The kernel stops without it | Measured |
| Empty settings store, `nvram-*` | Panic without it. Filled slots save nothing | Measured |
| The settings store's older format (CHRP) for macOS 12.3 and 12.3.1, not only for 12.0 to 12.2 | With the newer one (V3) their kernel panics when a program sets a variable, a fault in Apple's code that 12.4 no longer has | Read in Apple's source, panic and cure seen on a Mac |
| `manifest-properties`: `ECID`, `BNCH` | Panic in the signature checker without it | Measured with both. Which one it needs wasn't separated |
| Security properties that Apple's firmware sets | Drivers read them | Not tested one by one |
| `lp-sip0` = 0xfff | System protection is off in the guest, so that our own first program can run later | Not needed for today's test |
| `/arm-io/gfx`, `iosurface-mapper`, `avp-ctrr` removed | No screen, and no device behind them | Measured |
| Minimal tree: also no clock helper, panic device, PCIe or buttons | Fewer drivers to match and start | Measured. The saving is expected, still not measured alone |
| The interrupt controller keeps its third register range | The full tree panicked in 0.0.5, because our loader dropped the range for message interrupts | Measured |
| `avp-sealed-registers` kept | Others report that remote login needs it on macOS 27 | From others, not tested |

## Devices in the monitor

| Device | Why it's there | State |
|---|---|---|
| Interrupt controller of the framework | Handled inside Apple's hypervisor, without exits to us | Measured on a Mac |
| AES engine | The key store encrypts at its first start and waits forever without it | Measured |
| Clock (PL031) | The kernel waits up to 30 s for a clock | Expected. The wait is known from the kernel's source |
| Serial port | The log | Measured under QEMU's own |
| Anything else reads as zero | Some drivers look at registers but need no answer | Measured |

## Order and speed choices in the monitor

| Choice | Why | State |
|---|---|---|
| All processors created before the first one runs | The framework requires it for its interrupt controller | Measured on a Mac |
| Memory cleaned from the caches before the start | The guest starts with caches off and could read stale memory | Expected |
| RAM disk mapped with `--map-disk` | Copying 366 MB took most of the 80 ms before the kernel's entry | Measured on a Mac: about 40 ms less |
| Kernel put in place once, then mapped with `--map-kernel` | Unpacking and patching at each start costs the rest of that time. Each start still gets a random kernel address | Expected. The report times both |
| First program found by sampling every 0.5 ms | No change to the guest is needed | Measured on a Mac. The report compares starts without interruptions, to show what the sampling costs |

## The base

| Choice | Why | State |
|---|---|---|
| Apple's recovery system as the base | It comes with the restore image we already use, is made to run without a login, and holds the shell, network tools, the library cache, WebKit and a small browser of its own. The restore RAM disk used before has none of the last three | Answers commands under emulation |
| Decrypted with the key Apple's key service hands out | The recovery system for virtual machines is encrypted. Its header names Apple's public key service, and macOS's own `aea` tool decrypts it. Nothing is worked around, and each Mac does it for itself | Works on GitHub's Macs. The owner was told |
| Written anew as one HFS+ volume | The kernel mounts it without APFS's containers and snapshots. We leave out drivers for real Macs, and the same input gives the same bytes | As on Intel |
| Our two programs in the trust cache | The kernel runs only programs it knows before Apple's signature service is up. The list is ours to extend because we load it | Measured on a Mac for the first process |
| `uvm-net` signed with Apple's network entitlement | macOS lets only entitled programs name a network card. The trust cache makes the kernel accept the entitlement, so no kernel change is needed. The Intel route changes a string in the driver | Under emulation: `en0` is there |
| Root as a mapped RAM disk (`+base`) | No kernel change. Costs address space, not memory, since pages are read from the file when used. The guest counts the disk as part of its own memory | Under emulation |
| Root on our disk device (`+base-disk`), one branch of the kernel skipped | The kernel stops for any root disk that isn't a RAM disk or sealed by Apple ("rootvp not authenticated"). We turn the branch after that check into nothing, in memory. The disk itself stays read-only | Under emulation. The real Mac decides which of the two becomes the default |
| Kernel arguments `rd=md0` only for the RAM disk, `root-matching` with the partition's UUID for the disk | With several disks the root isn't always the first one. The UUID is the volume's own | Under emulation, root was `disk1` with two layers |
| Shown memory includes the mapped disk | The kernel compares the tree's `dram-size` with the arguments, and both with where things lie. Any other split stops it with "inconsistent DRAM size" or "total memory size" | Under emulation |
| `hostfs` keeps Apple's mark for protected files | With `SIP=on` the kernel takes a library cache only from files with that mark. Without it a start with all protection on probably stops at the first program | From the public source, not run yet |

## Our disk and network devices

| Choice | Why | State |
|---|---|---|
| Own virtio-blk, not the Intel monitor's | That one is tied to its block layer and one queue thread. Ours answers small reads on the asking processor and gives larger ones to four threads | Tests on Linux; the limit of 64 KB is a guess until the Mac run |
| Network frames over a datagram socket, in vfkit's protocol | gvproxy (Apache-2.0, used by Podman) speaks it and needs no administrator rights. A helper with vmnet can sit behind the same socket later | Under emulation |
| gvproxy built from its pinned source, with our filter (`vmm/net/gvproxy`, the same as in uvm) | As its makers build it, a VM reaches the Mac's localhost through 192.168.127.254, and the home network. A page's script in the guest's browser could do that too. `UVM_NET_LOCAL=1` lifts the filter | Tests on Linux |
| The card looks for the switch from its own thread | The start doesn't wait for gvproxy. What the guest sends before that stays in its queue | Tests on Linux |
| The card's settings area is 64 bytes long | Apple's driver showed an address of zeros with the 8 bytes that the fields need, and never read them | Under emulation: the card has the address we gave it |

## Windows

| Choice | Why | State |
|---|---|---|
| Apple's `launchd` takes over right after our services run (`uvm.launchd=1`), only for windows | The window server is started by launchd and asks it for its ports. A plain runner never pays for it. From outside, `kill -USR1 1` is refused on Apple silicon, so our process does it itself | Under emulation |
| It waits for the layers first | Our program that mounts them ends when launchd starts. Without the wait `/Volumes` stayed empty | Under emulation: both layers stay |
| About 40 of Apple's 240 background jobs | With all of them the window server wasn't up within minutes under emulation. The list is `kept_jobs` in `src/base.m` | Under emulation; it can get shorter |
| Not among them: `opendirectoryd` and `logd` | launchd refuses `logd` ("cannot be loaded on current os variant"), and `opendirectoryd` crashed every ten seconds, in recovery's own way of starting it too. Names of users come from `/etc/passwd` without it, as `id` shows | Being checked with a window |
| Two of Apple's scripts replaced by empty ones | They mount RAM disks over ours, which are in use by then | Under emulation |
| Apple's ParavirtualizedGraphics framework as the graphics card | The guest's own driver speaks to it, and drawing runs on the Mac's GPU. The framework is public; two calls of it for memory mapping aren't in the documentation | The guest's driver starts, frames arrive |
| One hidden display, and each guest window shown as a window of the Mac from its part of the picture | The window server starts without a display, but gives windows no picture then. The host's window holds the same IOSurface as the card, cropped by the layer, so no pixel is copied by us | Written. The next step takes each window's own surface |
| An app starts after `uvm-window --ready` succeeds, not once launchd says the window server runs | launchd hides `com.apple.windowserver.active` until the server takes connections, and answers 1102 before. An app that asks too early gets no windows. 0.0.8 asked launchd for the server's state | Seen under emulation, where the server runs and never gets that far |
| A small program in the guest, `uvm-window`, tells about windows and posts mouse and keys | It runs through the agent's vsock channel like any command. Its two entitlements come with the trust cache entry | Being checked |
| Recovery's own Web Browser first, Safari after it | Recovery holds WebKit and Web Browser.app, so a browser window needs no further download. Safari's shell is a part of 33 MB, but its library is only in the full system's library cache, 2.4 GB more. Started without it, Safari stops with "Library not loaded" | The browser: being checked. Safari: written, not run yet |
| Safari's libraries as a layer, not a second base | A second base with the full system's 2.4 GB of libraries would double what each image holds and what each start maps. As a layer they cost a VM without Safari nothing | Written, not run yet |
| The layer's volume is mounted on `/System/Library/dyld` | That is where Apple's `dyld` looks for the library cache when the boot loader names no other place. A layer says so itself, with `mount` in its `uvm-layer.json` | Its reading is tested on Linux |
| Process 1 sets `vm.shared_region_pivot` before it becomes launchd (`libraries` in `uvm-layer.json`) | The kernel shares one library cache among all programs from the first one on. This setting of Apple's kernel makes later programs take the cache anew, and only process 1 may use it. What ran before keeps the old one. No change to the kernel | From the public source, not run yet |
| Only the arm64e files of the cache, without `.map` and `.symbols` | The rest is for Intel programs and debuggers | Written, not run yet |
| Safari and the full system's other WebKit files in one volume on `/System/Volumes/Preboot/Cryptexes`, with links to it in the base | The same paths as on a normal Mac, which sandbox profiles and `dyld` name. The base gets an empty folder and two links | hostfs makes both volumes as wanted, on Linux |
| A disk's list of trusted programs lies beside it (`DISK.trust`), and `uvm-start` adds it to the kernel's | Apple signs these programs through a list, not each by itself. A VM without that disk doesn't trust them | Written, not run yet |
| The graphics card runs in our own process (`UVM_GFX=frames=1`), since 0.0.31. Until 0.0.35 at level 1 of Apple's framework, since 0.0.36 at its newest | Only there can we tell Metal where to keep compiled programs (`MTLSetShaderCachePath`), which with the guest's own is worth 1.5 s of Terminal's start ([kept.md](kept.md)). How the newest level works there is under 0.0.36 below. `deviceFeatureLevel=1` brings level 1 back, without blurred materials | On a real Mac, in the sessions of 0.0.30 and 0.0.33 |
| Until 0.0.30: the graphics card runs in a process of its own (`enableProcessIsolation`) at its newest level (`deviceFeatureLevel=0`) | Only there are blurred parts of windows drawn: with the card in our process at level 1, title bars were see-through. At the newest level macOS 27's driver asks for a memory space that Apple's framework refuses to a process like ours ("Task size too large"), and every drawing command fails; Apple's own process for the card may have it. Level 2 crashed our process on a real Mac, level 1 didn't. `UVM_GFX="NAME=VALUE,..."` sets either, and "Terminal, graphics card in the VM's own process" is the older way | On a real Mac in boot test 0.0.13. The usual way from 0.0.14 |
| The window server's own messages go to `/private/tmp/window-server` (`OS_ACTIVITY_DT_MODE`) | The base has no `logd`, so whatever the window server says to the log was lost | In boot test 0.0.10 |
| Our process says from where it is ended (`atexit` and crash signals, only with the card) | Apple's framework runs inside it. Under emulation the process once ended with a clean exit that nothing of ours asked for | In boot test 0.0.10 |
| `has-xart` and `ean-storage-present` are taken out of the device tree. `+key-storage` keeps them | They promise a storage for keys that this machine doesn't have. The key store's driver waits for it without end, `containermanagerd` waits for the driver, and each app in a sandbox (Web Browser, Safari) for that | In boot test 0.0.10, with and without |
| The guest's pointer becomes the Mac's own cursor over the window, and its place is counted from where the window really is | Two pointers showed. The Mac keeps windows below its menu bar, so a window can be lower than in the guest | In boot test 0.0.12 |
| A window that turns black keeps its last good picture for up to 3 s | The guest's window server draws a window black while it closes | In boot test 0.0.12 |
| The Mac's program stays in the Dock for as long as the guest's app runs. A click on its icon asks the app for a window, Quit asks the app to quit, a second Quit after 3 s ends the VM | The owner's rule: "we shouldn't change any application behavior". The app decides whether it ends with its last window | On a real Mac in 0.0.13. The guest refuses the event for the click with error -600, so the request falls back to Cmd+N |
| The name in the Dock comes from a small app folder beside the disks, such as `Terminal.app`, with a copy of our program | The Dock reads the name from the folder of the running program, and setting it later has no effect | On a real Mac in 0.0.13 |
| Name and icon in the Dock come from the app in the guest at run time | Apple's icons don't go into our app | In boot test 0.0.12 |
| The guest's window server is told to use the dark look (`SLSSetAppearanceThemeLegacy(1)`, by `uvm-window --ready`) before the first app starts | Recovery has the drawings of the dark look only (`SystemAppearance.bundle` without `Aqua`, `VibrantLight` and `FauxVibrantLight`), but programs get the light one. Then windows have no backgrounds, title bars no color, and a new tab ends Terminal. The setting `AppleInterfaceStyle` has no effect there. The light look needs those files from a full system; a user's Mac has them, so a base made from the Mac's own system can use either | On a real Mac in 0.0.14: title bars and new tabs of Terminal are right |
| The window server is told to begin (`SLSInitialEnableOfDisplayUpdates()`, by `uvm-window --ready`) | It holds back all pictures until `loginwindow` says so, which the base leaves out. Otherwise a timer does it after 30.0 s (`startupEnableUpdateTimeout`) | By hand in the running VM of 0.0.14 on a real Mac: 1.2 s in place of 30, 2 of 2. Built into 0.0.15 |
| `diskarbitrationd` and `storagekitd` stay among launchd's jobs, and `appleeventsd` gets one, which recovery lacks | Disk Utility lists disks through the first two. The third brings macOS's requests to an app, such as the one for a click on its Dock icon; without it they fail with -600. All three start only when asked | By hand in the running VM of 0.0.14. Built into 0.0.15 |
| The app's menus are read through accessibility and shown in the Mac's own menu bar. A chosen entry is pressed in the guest | Works for every app without a change to it. Hide, Hide Others and Show All act on the Mac's side, as for any app there. Keys still go to the guest as keys, so a shortcut does what the app does with it | Built into 0.0.16, not run |
| `uvm-window` and `uvm-draw` may use accessibility in the guest (`com.apple.private.tcc.allow`) | The guest has nobody who could allow it in System Settings. Without it the answer is error -25211 | Built into 0.0.16, not run |
| A guest window that others cover gets a picture of its own: visible parts are copied from the guest's screen, covered ones stay as last seen | All guest windows are drawn on one screen, so a covered window showed parts of the others, such as in Mission Control. Copying only happens while something covers it, plus four times a second as a reserve | Built into 0.0.16, not run |
| The guest's window server is told where the Mac's Dock is (`SLSSetDockRectWithReason`, by `uvm-window`) | Zoomed windows have to stop there. AppKit asks the window server for that place, so no Dock has to run in the guest | The guest's AppKit follows, under emulation |
| The key store's driver finds nothing stored after 50 ms (2.5 s until 0.0.39), in place of waiting for ever: ten instructions in the kernel's memory. For all starts since 0.0.17, `STORAGE_WAIT=on` takes it back | The driver looks for a storage called `AppleNVMeEAN`, which only a real Mac has. Until then `containermanagerd` waits for it, and each app in a sandbox (Web Browser, Safari, Calculator) for that. In an early build an answer at once stopped process 1 for ever in `AppleImage4`, so the pause was 2.5 s. On 27 December 2026 every pause from 1200 ms down to none started, on 27.3.1 and 26.6.2, and the long one had cost each app in a sandbox 2 s. 50 ms is a margin. A time limit for the wait makes the driver panic ("Failed to find NVMeEAN service", seen under emulation) | Under emulation, with 45 s in place of 2.5: the start goes through, a program opens the key store in 15 ms and asks for the lock state in 65 |
| Apps get `__OSINSTALL_ENVIRONMENT=1`, as Apple's launchd gives it to its own programs. Not the full system's Safari, which doesn't come from recovery | Safari of macOS 12 to 15 asks it whether this is recovery. Without it, it uses frameworks that recovery lacks and crashes | Safari on 12.6.1, 13.6, 14.6.1, 15.6.1 with and without |
| `ContainerMigrationService` is on the list of kept services, from macOS 14 on, where it exists | An app in a sandbox asks for it when its container is new. Without it the first start of each such app ends itself | Safari on 14.6.1 and 15.6.1 |
| `diskmanagementd` is on the list of kept services | In macOS 12 the helper of Disk Utility passes its work on to it. Without it the window opens and lists no disks | Disk Utility on 12.6.1 |
| macOS 12 only: `/product/device-colors` is 0 in the device tree | AppKit asks for the color of the Mac's case. Without this entry it waits 5 s for a driver of a part that only a real Mac has. A VM has no case, and with 0 AppKit doesn't ask | Terminal on 12.6.1: 5642 to 6480 ms without, 633 to 780 with |
| Apple's own name service (`mDNSResponder`) runs in place of our small one, with jobs of ours where the image has none | WebKit and Network.framework ask it by XPC (`com.apple.dnssd.service`). Ours spoke only the older protocol, so Web Browser got "no such host" | Started by hand on a real Mac, it answered |
| A script tells `configd` about the network card (`tell-network.sh`, by `scutil`) | Our own program sets the card up before launchd runs, faster than `configd` would, but the name service takes its servers from `configd` | The same commands on a real Mac |
| The script waits for the card's address only, and takes the network's first address where the route or the name server is gone | `configd` throws away the route when it starts. Web Browser then said "You Are Not Connected to the Internet" (0.0.17) | On a real Mac by hand: Network.framework's answer goes from "no route" to "satisfied" |
| `/` is mounted a second time in place (`mount -ur /`) before `diskarbitrationd` starts | Until then it's mounted from "root_device", and Disk Utility shows the system's disk as not mounted | On a real Mac by hand |
| `uvm-window` takes the Dock's name in the guest (`com.apple.dock.server`), keeps the port each app sends at its start, and speaks six of the Dock's messages (`window/dock.h`). All other requests get "unknown" at once | The app's own Dock entries exist only in what it tells the Dock. Without an answer, apps would wait. Apple's Dock can't be used: recovery has none, and it would draw on the guest's screen | Entries read and chosen on a real Mac |
| A window is minimized by the message with which the Dock ends that ("transaction complete"), sent by `uvm-window` after a click on the button, Cmd+M or the menu's entry | An app first asks `com.apple.windowmanager.server`, which recovery lacks, and drops the wish without an answer. An app that minimizes a window without the user isn't covered | On a real Mac by hand: window away and back |
| The Mac's window goes into the Mac's Dock and keeps its last picture. Taking it out there asks the guest's app for the window | The app knows that its window is away, as on any Mac | Test with a made-up guest, not run |
| `NSRunningInBaseSystem` is set to no in root's settings | In recovery AppKit turns the minimize button off. It asks the setting first, then looks for `/System/Library/BaseSystem`. Terminal looks for the folder itself, so its button stays off until the folder can go | On a real Mac: Disk Utility's button is on |
| A sheet gets no window of its own on the Mac. It's part of the picture of the window it hangs on | Its window is larger than it looks, for the shadow, and shows what's behind it there. The clicks reach it by their place | Listed right in the guest on a real Mac |
| `uvm-window` sends long lines in pieces of 16 KB | The way to the Mac took 64 KB at once. Calculator's icon has 67 KB, so its window never came | Cause seen on a real Mac |
| An app without an icon file gets the icon that macOS draws in the guest (`NSWorkspace`) | Startup Disk has only a description: a white symbol on gray | Not run |
| The guest's pointer is hidden, and the Mac's takes its look: size, hot spot and picture go over whenever `SLSCurrentCursorSeed` changes | The guest's window server draws the pointer into the picture, so it was in screenshots and stayed in windows that weren't in use. Programs still set its look, and the events that move it stay | Hidden, and arrow, text cursor and resize arrows told, in the guest on a real Mac |
| A window opens as soon as the guest has it. A spinner on the Mac's window color is always its lowest layer, and the guest's picture lies in front, on black | Holding it back until the first picture looked slow. Always there, it needs no moment of its own to appear. It rests while a picture is in front | Tested on a GitHub Mac with a made-up window |
| When the guest draws a window black, title bar and buttons included, the Mac shows a copy of its last picture for 0.15 s, then the spinner. After 5 s it shows the black | The guest does so while a window closes. The card draws into a few surfaces in turn, so the last good one turned black a moment later. A window that is really black must stay visible | Not run |
| `NSAutomaticWindowAnimationsEnabled` is off in the guest | Its windows would fade in and out over a black screen. The Mac's own windows move instead | Not run |
| The light look's files (`Aqua.car` and others that recovery lacks) come from this Mac's SystemAppearance.bundle, from macOS 26 on. On an older one the dark files stand in | A program over a white page turns to the light look, draws no bar and crashes with a new tab. The files stay on this Mac, in the VM's disk image | Not run |
| Fonts, Frameworks and PrivateFrameworks are layers of their own in the start with all libraries: recovery's fonts also one folder higher, and links to the frameworks of Apple's cryptex | CoreText and Safari look for them where a full macOS has them | Not run |
| Safari is started once for its container before it opens | The first start ends when it asks for a service that moves old files into the container | Not run |
| The guest's whole screen can take the place of the app windows, in one window or in full screen, by a menu entry and an item in the Mac's menu bar; a shortcut could clash with one of the guest's | Asked for, as other virtual machines have it. macOS and recovery's apps don't use that shortcut. All other keys go to the guest, so our own menus have no shortcuts there | Written |
| Going back shows each app window at its place. What was minimized meanwhile goes into the Mac's Dock then | Both views only show what the guest has, so nothing has to be remembered | Written |
| macOS starts the program for each app of the guest (`open`), and that program runs nothing of AppKit until there is something to show | The Dock bounces a program from its launch until it says that it has started. Asking for attention bounces in another way | 0.0.28, test on a GitHub Mac |
| The program that runs the VM has no place in the Dock, and the whole screen has a program of its own, "macOS VM" | A program's name in the Dock can't be changed reliably while it runs | 0.0.28, same test |
| The guest sends pictures of covered windows, taken by its window server (`CGWindowListCreateImageFromArray`) | What is covered isn't on the shared screen. Windows that nothing covers still come from the screen without a copy | Session |
| In the whole view the guest hears of a Dock without a size | The Mac's Dock isn't in the way there | Session |
| The guest draws its own menu bar in the whole view: launchd gets the job of recovery's `MenuBarAgent` before the first app starts, with a library of ours (`guest/bar.c`) that makes `-[NSWindow _shouldReallyOrderWindow]` say yes in that program | Asked for, as on any Mac. The program's window waits for the window server to put it on the screen, which never happens in the VM ([the search](../journey/notes/apple-silicon-16-menu-bar.md)). The apps themselves aren't changed. The Mac's menu bar has only our own menus there. If the guest has no bar, the strip isn't shown and the Mac's bar has the app's menus, as in 0.0.24 | Session, with four apps |
| `uvm-bar.dylib` says that it's arm64e, though it's built as arm64 | Apple's own programs load nothing else, and our compiler on Linux has no arm64e. The library signs the one function that it hands out | Session |
| macOS's sound server is taken out before Safari starts | With the full system's libraries it ends at every start, since recovery lacks its plug-ins (`AudioDSP.component`). WebKit's GPU process waits for it, and Safari ends that one after 3 s: empty pages. The VM has no sound device anyway | Session: pages show |
| Clipboard: the Mac offers only which kinds there are, while one of the VM's windows is in front, and the guest asks when something is pasted | So a program in the guest can't read along what's copied on the Mac. What a password manager marks as secret isn't offered, and a remote session gets nothing | Session, each side alone |
| While the whole view is up the card offers the guest one display mode of the view's size, and a program in the guest picks it with two pixels for each point where the Mac has that | The picture stays sharp and fills the window. If the guest doesn't take the mode, the picture is scaled and has bars | Not run |
| `os_variant_is_basesystem` can be made to say no: the VM's program changes `kern.osvariant_status` in the kernel's memory once launchd has set it. Off by default, `UVM_NOT_RECOVERY=1` | Terminal and Disk Utility turn off what they think recovery doesn't need. Without the folder `/System/Library/BaseSystem`, launchd itself starts a full macOS, checks the disk and the kernel panics after a minute. launchd asks first and stores the answer, all others read it there | On trial |

## Remote session

For trying things in the test VM on the owner's Mac without a new build for each question. Only in the test app, never in uvm.

| Choice | Why | State |
|---|---|---|
| Off until its button is pressed, and a red line in the window while it is open | Nobody should be able to reach a machine by surprise | Built |
| The user's own Cloudflare tunnel under a new DNS name, `cloudflared` as the app's child | No port has to be opened, and the free plan is enough. Cloudflare's quick tunnels need no account but aren't reachable from the machine that works on this | Used on a real Mac in 0.0.14 |
| `cloudflared` is downloaded at the set-up, a fixed version with a fixed checksum | 20 MB that no other test needs | Built |
| The certificate of the sign-in is deleted after the set-up | It could change every DNS entry of the domain. The tunnel's own credentials can only run this tunnel | Built |
| No `--overwrite-dns`, and the name that Cloudflare says it made is compared with the wanted one | An entry that exists stays as it is. With another domain picked at the sign-in, `cloudflared` makes `NAME.THAT-DOMAIN` | Built |
| The tunnel ends at a port of `127.0.0.1` from which each connection goes to a program of its own in the VM, through the agent's vsock channel | The VM has no network, and no way leads from there to the Mac's files or shell | Checked on Linux with the real agent |
| Our own SSH server, 200 lines of Go (`guest/remote`), and not recovery's `sshd` | Apple's needs keys and settings on a disk, a user database and launchd. Ours takes one key, runs commands and refuses passwords and forwarding | Its tests run on Linux |
| `cloudflared` runs under a shell that ends it when a pipe from our program closes | So it also ends when our program is killed | Checked on Linux |
| Other starts only from a fixed list (`remote_starts`) | The other end can't choose what runs on the Mac | Built |

## Still to separate

Each of these is on because it works, not because its share is known. After the first run on a real Mac, turn them off one at a
time: `-restore`, `-nobsdmgroot`, the minimal tree, the number of processors, memory size, the two key modes, copied against
mapped RAM disk.

## 0.0.21

- **Recovery's framework folders win over Apple's second copy.** Apple's holds only what recovery lacks. `hidden()` compares each disk with what it covers, and the app stops if a file is missing.
- **Safari starts without `__OSINSTALL_ENVIRONMENT`.** launchd in recovery gives this variable to every program, and LocalAuthentication throws an exception for ordinary questions when it's there.
  0.0.21 had told every program that this isn't recovery instead, by changing the kernel's answer in memory. With that the containers' keeper ends at once, and SFSymbols wants a bundle of private symbols.
  `UVM_NOT_RECOVERY=1` still does it.
- **An empty `SHKServicesOrder.plist` of our own**, in a folder with the links that a framework has. Safari ends without the file. Empty means no order.
- **The guest's closing animation is off, and the spinner shows only at opening.** The animation was the cause of the black window.
- **A window counts as drawn by how much of it is.** One point of color was enough before, which showed a nearly empty window.
- **Swipes use the second event that a trackpad sends**, with undocumented fields, taken from macrdp.

## 0.0.29

- **The Mac side waits for the guest's word that its window side is ready.** `uvm-window` tells the height that it keeps free for the menu bar once the window server is up and our stand-in for the Dock is
  in place, and `uvm-start` writes the file `windows-ready` then. The app was told to start before that, and lost up to 0.3 s in retries.
- **`uvm-window` waits by itself for the window server**, by asking for `com.apple.windowserver.active` every 2 ms. launchd can't be told to do it in the version that recovery has.
- **Our programs moved from the base disk into a layer.** Every change of a window program made a new base disk, 22 s. The base keeps only `uvm-init`, `uvm-net` and `uvm-task`, which run before any layer is there.
- **The layer is made by `hostfs`, as the base is**, in a few milliseconds and without `hdiutil`.
- **`uvm-task` stands in for `/sbin/mount`, `auearlyboot` and `init_featureflags`.** It runs Apple's own program, kept beside it as `NAME.apple`, unless the kernel's argument `uvm.tasks=N` says otherwise: 1 leaves out
  `mount -P 1`, which has nothing to mount here; 2 leaves out `auearlyboot`, which is for the firmware of accessories; 4 runs `init_featureflags` in the background. Off by default until it's measured.
  Under emulation the three take 0.2 s each instead of 7, 7 and 33 s.
- **Five ways to start in one comparison, in turns.** A slow moment of the Mac meets all of them, and the first round isn't counted since it reads the disks anew.
- **Experiments run in a sandbox**, whose rules are in `src/lab.c` and are tried from the inside before a session opens. One of them doesn't hold, and the dialog says so: programs in it can read
  how other programs of the same user were started. macOS 15 has no rule for that.

## 0.0.31

- **What the first start of an app leaves is kept on the Mac** ([kept.md](kept.md)). `UVM_KEEP=0` turns it off.
- **The short list of drivers and `uvm.tasks=7` are the usual way.** 20 of 20 pairs sooner, 105.9 in place of 128.7 ms to the first command, and 0.1 s less of launchd in eight of eight rounds. `DRIVER_LIST=apple` and `UVM_TASKS=0` take them back, `UVM_VMM_SECURE=1` includes both.
- **The program behind a window has no right to run a VM.** It's a copy of ours, signed without that entitlement (`uvm-windows`), since it only shows pictures.
- **No limit on the number of VMs in a session of experiments,** on the owner's word. Memory, disk, the number of programs and time still have one, so the Mac keeps room to breathe.
- **`uvm-task` is the same file whoever builds it.** The linker's UUID and names depended on the folder it was built in, and a changed `uvm-task` has the VM's system disk made anew, 22 s at the first start after an update. Now the UUID is a checksum of the contents.

## 0.0.32

- **The kernel's calls for keys that this machine hasn't got are left out.** They were the largest single cost of a start: 0.65 s of Terminal's 2.34. The loader reads each call's number from the instructions before it, so
  only calls that say 3, 4 or 5 are touched. macOS 12 to 14.0 make them too, without waiting for an answer, and there they go as well. A call that isn't found, or whose number can't be read, stays as it was.
- **`KEYS=process` is the usual way again.** With the other calls gone it takes the same time as one set of keys for all: 1678 and 1681 ms, eight starts each. It's nearer to what Apple means.
- **Two finds of the same night aren't used.** Both were ways round these calls: marking recovery's libraries as complete, so that no program checks all 24,240 classes, and having an idle processor touch the libraries' data
  early. Without the calls the first saves 0.02 s and would change a file of Apple's, so it isn't worth it.

## 0.0.33

From the click to Terminal's first picture: 1149 ms in place of 1690, ten starts each in turns ([measured.md](measured.md)).

- **The app starts as soon as the window server answers.** A small program in the guest (`uvm-where --with`) waits for the window server and then starts the app at once. Before, the Mac asked for the state of the guest and gave the word.
  The step "the app is told to start", 0.25 s, was gone with it. Half of that had been a wait in our own order.
- **macOS's list of installed apps is kept** like the graphics programs ([kept.md](kept.md)). LaunchServices needs 0.6 s to write it, and Terminal waits for it. It only shows now that the app starts early.
- **The Mac's `open` runs beside everything else.** It takes 65 ms to start the program that shows the windows, and nobody has to wait for it. If it fails, that program is started directly, as before.
- **The size of the Mac's screen comes from the app that has it already.** Asking for it anew took each VM 25 ms.
- **The window server starts with launchd's first services** (`RunAtLoad`), not when the first program asks for it. 22 ms.
- **`uvm.tasks=8` leaves out four more programs that launchd runs one after the other before its first service.** `init_data_protection` prints "No SEP present on this device" and ends; `cc_fips_test` runs the self-tests that a certificate
  asks for, on a library that works the same without them; `BootCacheControl` plays back what the last start read, and this data volume is empty at each start; `aidearlyboot` updates the firmware of accessories and says "No Early Boot Accessories".
  launchd restarts the machine if one of these ends with an error, so our stand-in ends with 0. Without the argument Apple's own programs run.
- **The data volume's folders are made by our own program** and no longer by a script, whose shell started `mkdir`, `chmod`, `mount` and `cp` one after the other: 45 ms.
- **`uvm-init` no longer waits a flat 20 ms** before it becomes launchd, but only until its own services are gone (`vmm/guest/init.c`, on arm64), 1 ms as a rule. Since it's arm64e, a Mac builds it, once
  (`.github/workflows/apple-silicon-parts.yml`).
- **Memory is taken over ahead** (`MEMORY_AHEAD`). The first touch of each 16 KB page in a VM costs an exit to the Mac. Threads of the Mac can't take that over, because what they touch still isn't in the VM's own page tables. A processor can.
  45 ms. A second and a fourth such processor bring nothing more.
- **The check of signed pages is left out** (`PAGE_CHECKS`). 30 ms.
- **Tried and not used:** idle processors that never sleep (`wfi=0`), six and eight processors, one set of keys for all processes, and starting six services by hand before an app asks for them. The last one works, the services are up
  0.3 to 0.5 s sooner, and the whole start gains 10 ms at most.
- **A session of experiments without windows ends the window program with a line.** AppKit ends a program that can't reach the window server with a crash report, which then shows on the owner's screen.
- **The comparison's close look is taken with the fast way,** and the ways of 0.0.30 and 0.0.32 keep their order and their waits, though not their base disk.

## 0.0.34

Older versions of macOS ([measured.md](measured.md), [loader.md](loader.md)). All of it concerns the small system without launchd and windows.

- **Our loader says that this is a restore system** before the start of macOS 12 to 15 with a RAM disk. launchd says the same later. Without it `/dev` doesn't work and each start takes 1.65 s more.
- **Kernels up to macOS 13.3.1 no longer expect a bit that newer processors don't have.** Apple's check stays, its value is right for this processor. The Mac says whether it has the bit (`hw.optional.arm.FEAT_SSBS`).
- **Our first program finds the drivers' port under the name that macOS 12 has** (`vmm/guest/net_iokit.c`), is built for macOS 12 and later, and doesn't wait for a line at the console (`vmm/guest/init.c`), for which 12.x, 13.0 and 15.x waited.
- **"It answers a command" is too little for a test.** All twelve versions passed that, 60 of 60, while a shell hung or had no `/dev/null` in eight of them. The test now does work in a shell too.
- **Not done:** the extra 0.15 s of 15 and 26, which is unpacking of files that our own base has unpacked already.

## 0.0.35

The same as 0.0.34, which nobody was given: its look on a Mac stopped at faults of the check itself. The check compares what our declarations of Apple's functions lead to with what Apple's own lead to. All 176 values were right.
Three declarations now lead to the same instructions too (the width of the modifier keys' names, the middle of a rectangle, `MIN`), and the check no longer minds the numbers that a compiler gives to blocks.

## 0.0.36

**Blurred materials with the card in our own process.** Two faults of Apple's framework (macOS 26.7) stood in the way, both in how it treats a card that isn't in Apple's separate process:

- From level 3 on it tells the guest that a program may have more than 32 GB of graphics memory (`_supportsLargeUserTasks`). `createTaskID:…` then refuses exactly that for every task of its own process, with "Task size too large". Every
  drawing command of the guest failed after that. We take the promise back right after the device is made and before the guest has asked. macOS 27's driver is content with ordinary sizes.
- `PGLocalTask` has no `writableCursorFromVirtualOffset:length:`. Its base class ends the program there. It does have `cursorFromVirtualOffsetInternal:length:needWritable:`, which gives the same kind of result, so our program adds the missing
  function to the class in its own memory: four instructions that set the last argument and go on there. No file of Apple's changes. Once Apple adds the function, ours isn't added.

Both only if the framework looks as we know it, down to the function's types. Otherwise the card goes to level 1, as before.

- **What it brings:** what is behind menus and materials shows through softly again, also in web pages (`backdrop-filter`). The guest's card now has Apple's families 1 to 5, before only the Mac ones.
- **What it costs:** nothing that we can measure. Terminal takes 1149 ms (1131 to 1177) against 1151 (1134 to 1175) at level 1, ten starts each in turns, in the sandbox, on mains power (its power mode can't be read), load 2 to 5.
- **WebGL isn't missing because of the card.** Recovery's library cache doesn't have WebKit's 3D library (`libANGLE-shared.dylib`), so Web Browser never had it. We had blamed the card in 0.0.31. Safari starts with the full system's
  libraries and showed WebGL until 0.0.30. At the new level that isn't tested yet.
- **The kept files of 0.0.35 and before aren't used any more,** because the guest compiles for another card. The first start of each app makes new ones.
- **Looked at in 120 pictures** of windows with seven materials and a menu, 60 at each level: none is drawn wrongly. In some the menu had closed by itself (7 at the new level, 1 at the old). A second series with notes of the app's own events: 3 of 58 and 1 of 50, each time
  right after another program took the foreground. So it isn't a fault of drawing. Which program that is, is open.
- **Tried and not used:** another rate for the VM's screen. 120 pictures a second instead of 60 took 37 ms longer (1220 against 1183), 30 and 20 looked 19 and 35 ms faster at first and not at all in a third series (1253 against 1246).
- **All protections on, looked at once more.** The start ended early on the lab's system disk: `init_data_protection` is a link to `seputil`, and a hand-made change of that disk had written our program through the link, over Apple's. A disk
  that the app makes isn't built that way, and the check on a Mac verifies Apple's signature on `seputil` there. Apple's program also ends well under the name `init_data_protection.apple`, which it has on our disk.

## 0.0.37

**Terminal's settings from its first two starts are kept.** A third of Terminal's start was work that an ordinary Mac does only once or twice in its life. At its very first start Terminal imports Apple's profiles one by one (106 ms) and
builds its whole Settings window, unseen (248 to 286 ms). At the second it does part of that again, because one entry (`DefaultProfilesVersion`) is still missing. Then never again. In our VM every start was the very first, because `/private/var` is
empty each time.

- **What we do:** after the first and after the second start the Mac keeps what `defaults export com.apple.Terminal` gives, 37 KB each. From the third start on, the VM has the second file before Terminal opens. The app isn't changed, and it finds what
  it left itself.
- **What it brings:** six starts each in turns, in the sandbox, on mains power (its power mode can't be read), load about 5: 830 ms (812 to 896) from the click to the picture, against 1234 as before. With the file of the first start only: 1140. With the
  finished build, four starts one after another: 1969, 1124, 789 and 843.
- **Why both files:** the shortcut would be to write the missing entry ourselves. Then the file would be ours and not Terminal's, and would have to be right for each version.
- **Why through `defaults`:** macOS's settings service holds changes in its memory. A copy of the file may be older.
- **Nothing visible changes:** pictures of the window with and without are the same.
- **Only Terminal.** Startup Disk and Web Browser write no settings of their own. Disk Utility does, but nothing shows that it would gain from them.
- **Off** with `UVM_KEEP=0` and with `UVM_VMM_SECURE=1`, like all kept files ([kept.md](kept.md)). Read in the code, not run with this version.
- **What we had wrong:** we took these 0.4 s for Terminal's drawing of its own interface, with nothing to cut unless the app changes. Our samples had shown only the innermost functions, and 109 of 132 whole call chains had been torn. Walking the frame
  pointers from outside the VM showed who had asked for the work.
- **Next in line, not tried to the end:** more than twenty of macOS's services translate the text of their sandbox rules at each start, 9 to 28 ms each, about 270 ms of processor time while all four processors are busy. How much of that the
  start waits for isn't measured.

## 0.0.38

**Experiments on this Mac may use 128 GB instead of 40, and leave at least 16 GB free instead of 20.** The owner's own choice, after a session had ended by itself at the old limit. Copies of system disks share their blocks and take almost no
room, but the app counts each in full.

## 0.0.39

**No cuts for single apps.** The owner's rule of 27 December 2026: what is made for one app doesn't last once a full macOS starts, or an app that nobody has seen before. A minute later he made it milder: a cut that
helps several of Apple's apps is enough, and so Terminal's settings may stay if the same can be done for others. Each cut says which apps it was measured with.

- **Terminal's kept settings (0.0.37) are off** unless `UVM_KEEP_SETTINGS=1`. The figure to quote for Terminal is the one without them, about 1.1 s from the click to the picture and not 0.8.

**One more of Apple's servers for experiments:** `fcs-keys-pub-prod.cdn-apple.com`, by its exact name and for https only. Apple's recovery images are encrypted from macOS 15 on. Apple gives the key out publicly, but its key server
`wkms-public.apple.com` now only answers with the address of this second one. The sandbox refused it, so 15.0 to 27.0 couldn't be tried in a session.

## Older macOS versions with windows (27 December 2026)

Terminal, Disk Utility and the browser open in Apple's recovery system of macOS 12.0.1, 12.6.1, 13.0, 13.6, 14.0, 14.6.1, 15.0, 15.6.1, 26.0, 26.6.2, 27.0 and 27.3.1, each with its own kernel, libraries and apps. The browser is Web Browser
from 26 on and Safari before. Only 27.3.1 did so before that night. All fixes are general, and none names an app. Four more are in the tables above: the short pause of the key store, `__OSINSTALL_ENVIRONMENT`, the two services
`ContainerMigrationService` and `diskmanagementd`, and `device-colors`.

- **The display's own memory.** The window server of macOS 12 to 27.0 asks IOSurface for memory from a region called `PurpleGfxMem`, and sleeps for ever when nobody has made it. IOSurface makes it from the entry `/vram` in the device tree, where
  Apple's boot loader writes an address and a size. Ours had left it empty, and 27.3.1 doesn't ask, so it never showed. The loader now keeps 128 MB at the end of the guest's memory for it whenever there is a graphics card. For a few hours it did so only before 27, until 27.0 hung in the same place.
- **`uvm-task` without the arm64e mark** up to 26. It stands in for `/sbin/mount` and others before launchd's first service. With only the mark, and code for arm64, it ends at once there (signal 11), and launchd stops the system. 27 lets it
  run, and there the mark saves a second mapping of the libraries. Why the older ones don't isn't looked into.
- **`NSRunningInBaseSystem = NO` only from 27 on.** It gives windows back their yellow button, which AppKit turns off in recovery. In 26 AppKit then also asks for Spotlight's library when a window gets its title, and recovery hasn't got it, so
  every app ended. Up to 26 this now stays as Apple has it, and the yellow button is off.

The system disk for them is made inside a 27.3.1 VM, from Apple's own image of that release: the sandbox of an experiments session doesn't allow `hdiutil`. From 0.0.40 on the app makes them itself, with `hdiutil`, for **In Another macOS**; that way was checked on GitHub's Macs for 12.6.1 and 26.6.2, without starting them.

## 0.0.40

**An app's first start ever uses what the last app left:** `own_or_last` in `src/main.m`. This is for apps that nobody has seen before, and it brings their first start down to the time of the later ones, 0.3 to 0.7 s less ([kept.md](kept.md)). The
switch is the one for all kept files, `UVM_KEEP=0`.

**An app's kept settings have a form for any app now, and stay off.** Of six apps only Terminal gains, 0.1 to 0.45 s on each of the twelve versions. `UVM_KEEP_SETTINGS=1` switches them on.

**Every security check on** (`UVM_VMM_SECURE=1`), looked at in more versions:

- 27.0 opens Terminal in 4.2 to 5.2 s and 26.6.2 in 4.3, from the click to the picture.
- Apps in a sandbox never opened that way, because it also took back the key store's short pause, and then the store waits for ever. That pause isn't a security check, so `UVM_VMM_SECURE=1` leaves it alone now. Web Browser opens in 3.2 s in 26.6.2
  and 3.9 in 27.0, one start each.
- **15 and older don't open with it yet.** With the system disk in memory (`ROOT=memory`) 13.6, 14.6.1 and 15.6.1 hang. The kernel of 13.6 says there that launchd's libraries aren't in the list of trusted code. With SIP on, 13.6 stops with a panic in its first
  second. 15.6.1 needs only `ROOT=disk` beside it and opens in 2.1 s. The other checks (`NONCE_WAIT`, `PAGE_CHECKS`, `DRIVER_LIST`) work in 13.6 and cost nothing that shows.

## 0.0.41

**Translated sandbox rules can be kept, off for now** (`UVM_RULES=1`, macOS 27 only): 0.07 to 0.12 s less for every app that we measured in 27.0. What it does, the figures and why it's off: [kept.md](kept.md). How it's done:

- **The path of the translator is changed, not its code.** `libsystem_sandbox` loads `/usr/lib/libsandbox.1.dylib` by name. The name lies in the library cache once, with the same neighbors in all twelve versions, so `src/rules.c` finds it by them and needs no address. It writes
  `/usr/lib/uvm-rules.dylib` there, renews the checksum of that page and tells the kernel to trust the new file. Only our own copy of the disk changes.
- **The same bytes reach the kernel.** A result is used only if the service's name and all parameters are the same, character by character, and its checksum is right. It comes on our read-only disk, so a VM can't change it for the next one. Results are only taken from a start that no person has touched.
- **Not chosen:** no rules at all (as fast, and it takes the protection away), shorter rules (half the gain, and other rules).

**A VM ends with the program that started it** (`END_WITH_PARENT=1` for `uvm-start`, set by the app). Before, a VM whose starter was ended by force went on for up to 20 minutes, with its memory. `uvm-start` looks once a second.

## 0.0.42

**Translated sandbox rules are kept, on by default and in every version from 12 on.** Each app that we measured opens sooner, 0.03 to 0.16 s, with one exception that stays the same. The figures, why it's safe between VMs and how to take it back: [kept.md](kept.md).

**Our libraries for Apple's programs have their pointers in the form that Apple's first arm64e programs had** (`guest/platform.py`). In a file that is marked arm64e and has no chained fixups of today's kind, dyld takes the list of bindings as that old form. There the list only names the functions, and
each pointer in the data says which name belongs in it and where the next pointer is (`parseOrgArm64eChainedFixups` in dyld's MachOLayout.cpp). zig's linker writes the plain list. In macOS 27 that works too, but in 26 and older no function of another library was ever filled in, and the first call ended
the program. That was the crash of the first service with our rules library, and also why our stand-in for the small start tasks had to go without the mark there. With the chain it runs with the
mark from 12 to 27 (tried on 26.6.2 and 12.6.1), so `uvm-task-plain` is gone and one program serves all versions.

**Every check on (`UVM_VMM_SECURE=1`) starts macOS 15 too.** With the base disk in memory (`ROOT=memory`) 12 to 15 hung, because Sandbox there wants a protected start disk before it allows anything else, unless the kernel says that it's a restore system. Our loader already said so for a disk that isn't in memory's place, and now it
does for this one too. Terminal opens with all checks on 15.6.1 in 2.2 to 2.3 s and Safari in 2.8 s (one or two starts each, the owner's M5 Max). 12.6.1 still stops with `SIP=on`: launchd takes macOS's own services for foreign ones. 13.6 and 14.6.1, tried again with their own lists of trusted programs, stop there too. Solved after 0.0.43, see below.

- **What it costs:** in this mode Sandbox of 12 to 15 takes the VM for a restore system and doesn't look for protected disks. So there it's not quite every check. (After 0.0.43 the start disk is a protected one there too, see below.) `+launchd-tells` leaves the word out, and then these versions don't start this way.

**`uvm-where --crashes` tells where any program of macOS crashes**, services and helpers included. macOS's own crash reports need services that we don't start.

**Beyond the first picture, older versions** (26.6.2, 15.6.1, 14.6.1, 13.6 and 12.6.1, with the lines that the Mac's side sends for keys, menus and the mouse): typing in Terminal, "About" from the menu and moving a window work in Terminal and Disk Utility on all five. The network is there on all five (address, name and page from the VM's own
gateway; the experiments have no way further out). Safari and Web Browser show that page on 26.6.2, 15.6.1 and 12.6.1. Two faults are open:

- **14.6.1: Safari's page helper ends itself.** WebKit makes an AppKit application object in it, AppKit asks whether the app avoids the camera's notch, and for that CarbonCore looks at the mounted disks with the help of `coreservicesd`, which the helper's sandbox forbids. Here CarbonCore of 14.6.1 gives up (`abort`), while 13.6 and 15.6.1 go on without.
  It isn't one of our disks (the same without them) nor the kept rules. 14.0 isn't affected. What a real Mac's recovery does differently is unknown.
- **13.6: Return does nothing in Safari's address field.** The key goes through the menus first. The File menu's Share entry wants LinkPresentation, which this recovery doesn't hold, and the exception ends the handling of the key. 13.0 and 14.0 didn't take a typed address either, cause not looked at.

## 0.0.43

**Symbols are recovery's own, not the Mac's.** Since 0.0.23 a small disk had put the Mac's `CoreGlyphs.bundle` over recovery's. A Mac with 26.7.2 has none of the symbols that came with 27, and Safari of 27.3.1 ends when one that its menus need is missing. The VM mounts disks as they appear, and this one lay inside the folder of
another, so it was covered in about half of the starts and Safari opened in those. Without it Safari opened in 3 of 3 starts and Calculator looks the same. The private symbols (`CoreGlyphsPrivate.bundle`), which recovery lacks altogether, still come from the Mac. Calculator's button at the top right is empty with either file, cause open.
`test/disks.sh` fails if a disk is ever again meant for a folder that another one brings.

**Kept sandbox rules are taken at an app's first picture and at every start that has new ones** ([kept.md](kept.md), "When they're taken"). Tried with a key pressed 0.3 s after the picture in each start of Web Browser, from nothing kept, on the owner's M5 Max, load not noted: 0.0.42's code never kept any and took 789 to 798 ms from the second start
on, this one kept 75 KB in the first start and took 786 ms in the second, which makes a new disk for them, and 682 in the third.

## 0.0.44

**Every check on (`UVM_VMM_SECURE=1`) starts macOS 12, 13 and 14 too.** launchd counts a service as macOS's own only if its list lies on a protected disk, and Sandbox of 12 to 14 protects none in a restore system, which our loader says that this is. Three changes, none of them in the kernel:

- **Process 1 marks the start disk** with macOS's own call (`sandbox_enable_root_translation`) just before launchd starts, only up to macOS 14 and only with the checks on. launchd marks the Data volume the same way. With that the start disk is protected in 12 to 14 from launchd's start on, whatever the kernel calls the system; 15 protects it by itself. Only the first 0.1 s, in which nothing but our own first program runs, and our own disks go without. `uvm-init` needs the entitlement `com.apple.private.security.system-mount-authority` for it (`vmm/guest/init.c`).
- **A file of ours in one of macOS's own folders is marked like its neighbors** (`protected folders` in the list that `vmm/hostbase/hostfs.c` reads), because launchd asks that of its list of services.
- **`uvm-where` has the entitlement `com.apple.private.set-exception-port`.** It starts the apps and asks for their crash reports. From macOS 14 on, with SIP on, the kernel ends a program that does so without this entitlement (`set_exception_behavior_allowed` in XNU's ipc_tt.c), so no app opened there.

Terminal and then the browser, from the click to the first real picture, one start each with a talkative kernel, load 2 to 6, power mode not known, the owner's M5 Max: 12.6.1 1723 and 2226 ms, 13.6 1761 and 1773, 14.6.1 2011 and 2241, 15.6.1 2377 and 2891, 26.6.2 4523 and 3396, 27.3.1 5243 and 3345. These show that it works, not how fast it is.

**On macOS 14 `/System/Volumes/Preboot` is a volume of its own**, a tmpfs of 16 pages (`vmm/guest/init.c`). That was the crash of Safari's page helper on 14.6.1: CarbonCore notes the start disk and the Preboot disk in every program that may not ask `coreservicesd`, and ends the program if both are the same one. On a Mac they never are. In two starts without the small disk the
helper crashed again and again, in two with it never, and Safari showed its own page about a server that it can't find (the experiments have no way to other servers). It helps every sandboxed program of 14, not only Safari. Not on other versions, because they don't need it.

**`uvm-init` and `uvm-net` still come from a Mac, once per change of their sources.** We tried to make them on Linux by marking an arm64 program as arm64e, as we do for the small ones. The program ends at once: in a real arm64e program each pointer to a function is signed, `pthread_create` checks that, and only Apple's compiler writes the signing.

## macOS 11.3 (after 0.0.44)

macOS 11.3 is the first version with a kernel for VMs, but Apple's restore image has no device tree and no joined drivers for one. The work on VirtualMac1,1 makes both on the Mac ([virtualmac1-1.md](../research/virtualmac1-1.md)). The loader has three things for it, all found on the owner's M5 Max on 27 December 2026:

- **A list of the processors and one place for each one's half of the interrupt controller** (`gicr-cpu-phys-id-list` and `reg` of `arm-io/gic`). Without the list 11.3's driver panics, "Failed to map GICR registers because the gicr-cpu-phys-id-list is not present in EDT", and with more than one processor it wants them apart. Only for a device tree that asks for the list with an empty one: 12.6.1 panics in its own driver if it gets the same.
- **`vm_compression_limit=131072`** (2 GB in pages of 16 KB) for every kernel before macOS 12, unless the caller gives one. The kernel has an iPhone's small range of addresses but asks for room for sixteen times the memory, like a Mac's, and panics in `vm_compressor_init`.
- **PCI interrupts from 32 on.** 11.3's driver adds the device's number to 32 and never reads `interrupt-base`. So our tree for it says 32, and no code changes.

38 of 38 starts with 1, 2, 4 and 8 processors and 4 GB answered the first command, the last six with the code as it is here, 112 to 122 ms after the start once the files were in the Mac's memory (load 2 to 5, power mode not known). 12.0.1, 14.6.1 and 27.3.1 start as before. With a disk of 12.6.1 behind it the kernel finds the disk, mounts its system and starts its first program, which then ends because its libraries are of another version. Still missing for windows and apps: 11.3's own recovery disk, and a RAM volume (its recovery kernel answers "Operation not supported by device" to tmpfs).


## Memory packed in software, macOS 11 (0.0.70)

When memory runs short, macOS packs pages that nobody uses. macOS 11's kernel is that of a real chip (T8020) and does this with two instructions of Apple's own. In a VM they are undefined, and the kernel panics, first seen on 31 December 2026 in 11.7.10 when a program of ours used 3.2 of 4 GB. In front of each of them the kernel asks whether the chip has them, and has ordinary code for the other case. `packs_itself` in old/place.c makes both questions go that way, one instruction each.

- **Tried on the same Mac:** a program that uses 3.6 of 4 GB runs through, with 1.9 GB packed into 8 MB (its pages are nearly empty). One that wants 5 GB is ended by the kernel, as on a Mac without a swap file, and the VM goes on.
- **Not taken:** `vm_compressor_codec=1`, an argument in Apple's public source that chooses another method. The kernel gets it and still packs with its own instructions.
- **Cost:** the software way takes more processor time per page. It's only used when memory is short. Not measured.
- **No switch**, since the way back is a panic.

## A disk that keeps its writes (after 0.0.44)

**`WRITES` and `ROOM`** ([uvm-tool.md](uvm-tool.md)) are for the GitHub runner and for work that goes on after a stop. Both are off unless asked for, because a start that nobody goes back to is quicker and simpler with a disk that can't change.

- **Intel's file format and code**, not a second one: `vmm/hv/src/lib/block_cow.c` as it is on `master`. Our disk has several threads and that code expects one, so `block_if.c`, which serves both VMMs' disks, holds a lock around it.
- **Free space comes from `hostfs`, not from a second disk** (`room` in the list that `vmm/hostbase/hostfs.c` reads). It also leaves 512 empty nodes in the catalog and a small tree for extended attributes, or macOS makes both when the disk becomes writable, with hundreds of MB of zeros. `test/room.sh` has `fsck.hfsplus` look at the result.
- **The guest's part is Intel's `writable.c`** (`vmm/guest/writable.c`).

## Three small waits on the Mac's side (after 0.0.44)

Timed on 27 December 2026 on the owner's M5 Max with 27.3.1, 10 starts of each app and setting in turns ([measured.md](measured.md)):

- **Everything that the guest or the person waits for runs with the priority of the VM's processors** (`vmm/hv/src/modern/quick.h`). In 0.0.45. Without it (`UVM_THREADS=plain`) the times are the same within what one start differs from the next, on a Mac that has little else to do. It stays for one that has.
- **uvm-window looks every 4 ms until the first app has a window**, for 10 s at most, and every 16 ms from then on. In 0.0.45. Not timed on its own.
- **One window that nobody sees, while the VM still starts.** In 0.0.45. Without it Disk Utility came 14 ms later and Web Browser 7 ms later in one round, which is less than what single starts differ. The setting that took it back is gone.
- **The start disk in the guest's memory (`ROOT=memory`)** opened Disk Utility 39 and 42 ms sooner in two rounds, Web Browser no sooner and Terminal 14 ms later. So it stays off, except for macOS 11.

## A stop that doesn't wait (kept writes, after 0.0.44)

The first VM that kept its writes was asked to stop on the owner's Mac and was still there after 10 s, so it was turned off by force. The kernel's own way to halt first asks every program to end, waits up to 3 s for those that want to be asked and up to 10 s for those that are ended by force, then unmounts each disk. Which of them held it up wasn't seen before the session ended.

With such a disk our first program now does it in another order: it ends all other programs, puts the system disk back to read-only, by force if a file is still open, and halts with `RB_QUICK`, which skips the kernel's rounds. HFS+ marks a volume as properly closed when it goes back to read-only, so the next start needs no check. If the disk doesn't go back, the kernel's own way follows, as before. A VM without kept writes, or one that launchd runs, stops as before.

On the owner's Mac, 28 December 2026: `uvm stop` takes 0.21 s, exit 0, and the next start needs no check (two whole runs of the uvm tool's own try).

## macOS 11.3 without volumes in memory (not run yet)

From macOS 12 on `/System/Volumes/Data` and `/Volumes` are volumes in memory (tmpfs). The kernel of 11.3's recovery says "Operation not supported by device" to that. There our first program makes the system disk itself writable, and what the VM writes goes to a file on the Mac that's deleted as soon as it's open (`WRITES=/dev/null`, with a disk made with `ROOM`). Considered and left out: a disk image in the Mac's memory, which needs macOS's own services that early, and an empty second disk, which would be one more disk to find and to mount for the same result.

## macOS 11.0.1 to 11.7.11 (0.0.45)

- **The kernel is made on the person's Mac** (`old/fetch`): `kernel.release.t8020`, the kernel for the developers' Mac with an A12Z, joined with drivers of the same release. It's Apple's production kernel, asks for no protected level, and is in every release. The M1's kernel needs a level that a guest can't have, and a kernel of our own would need drivers that Apple doesn't publish. 11.3 has a kernel for VMs and uses that one.
  Nothing of one release goes into another. `old/` imitates the few parts of the A12Z's machine that this kernel looks for.
- **The time comes with the start line** (`uvm.clock`, `vmm/guest/init.c`). This kernel reads only the clock chips of real Macs and said 1970, with which no certificate is valid.
- **WebKit's switch between writing and running a page** is a register of Apple's processors that a guest hasn't got. The kernel is changed to answer for it (`old/place.c`), else Safari ends as soon as its JavaScript starts. No program is changed.
- **Without borrowed drivers 11.0.1 to 11.3 draw with the processor** (`SCREEN=plain`, the default until 0.0.66): they have no driver for a VM's graphics card. Their window server draws only for displays of Apple's chips, or for a made-up one when there is none. `window/mirror.h` copies that one to the screen that the Mac shows. A stopgap, until macOS can be given a display that it takes for one of Apple's.
- **The A12Z's own registers are answered inside the VM** (`answer_inside` in `old/place.c`). Newer processors don't have them, so each use left the VM, 3.2 million times in 6 s with Terminal, and every program took two to three times its processor time. The kernel only reads back what it wrote. `S3_4_c15_c0_4` (keys for signed pointers), `S3_4_c15_c2_1`, `_c2_0` and `_c2_6` (rights of pages) become `SCXTNUM_EL1`, `TPIDR2_EL0` and the addresses of the last two hardware breakpoints, which the processor keeps for each VM and this kernel doesn't need. Four counters of what programs do read 0. The kernel's own copies of those instructions, which it compares with its code, are changed along, and its wait for the A12Z's word that its key is in place is cut.
  Cost: two hardware breakpoints fewer for debuggers in such a VM. Terminal with the plain screen: 11.0.1 1.02 s against 2.41, 11.7.11 1.04 against 2.34. `UVM_SPARE=0` leaves the kernel as it is. 11.3's kernel for VMs doesn't use these registers.
- **These kernels get no serial port that they know** when `serial=0`: they write each message there whatever the start line says, two exits for each letter, 51,000 in all. Leaving out "boot-console" in the device tree didn't stop them, another name for the port does.
- **Two notes of the kernel about its text screen are left out with `SCREEN=plain`**: it writes them into memory that it has made read-only itself, and panics when a program opens the screen.
- **Two pixels for each point** (`window/two.h`, tried after 0.0.62). The display that the window server makes up for itself has 1920 x 1080 points with one pixel each. A display that a program makes (`CGVirtualDisplay`, private, in macOS since 10.14) has the Mac's size and two pixels. Our `uvm-window` makes it before anything else, 0.26 s beside the app's own start, and the window server's own one goes away by itself. The start line names the size (`uvm.two`), only where the Mac's screen is that fine. **Off by default since 0.0.65**, `DOTS=made` turns it on: where the processor draws, Pedro puts speed before sharpness (30 December 2026). It would come back only with a graphics card that draws, and only if that is at least as fast.
  Tried before, without effect: `DisplayResolutionEnabled`, an override for the display in `/Library/Displays`, the window server's `virtualDisplay...` names in its settings, setting the display's attributes from outside (the driver refuses), `SLSConfigureDisplayResolution` (not implemented). With the graphics card the same display draws, but the card can't show it: mirroring goes through M2ScalerCSC, a part of Apple's chips.
- **macOS 11's Recovery draws with the graphics card, with drivers from elsewhere** (`release_drivers`, on by default in 0.0.67, off again in 0.0.68 and 0.0.69, on again for all of macOS 11 since 0.0.70). Pedro, 30 December 2026, asked whether 11.0.1 to 11.3.1 should use 11.4's: "On by default, keep it documented and let the user disable this patch at their command". 11.4 to 11.7.11 take what Recovery lacks from the full system of the same release. Off: `OLD_GRAPHICS=off`, the tick in the app's window, or `UVM_VMM_SECURE=1`. Each file, what's changed in it and what was tried where: graphics-before-11.4.md. The reasons for how it's done:
  - **On by default only for releases where all of Recovery's apps passed on a real Mac, with a proof that the card drew.** That holds for all of macOS 11 since 31 December 2026, with the three changes that follow. 0.0.67 took "Terminal has drawn" for enough, and 11.0.1 then ended with Disk Utility and Safari. The user's own choice, the tick or `OLD_GRAPHICS`, goes before our default.
  - **Core Image doesn't ask for MetalPerformanceShaders** (`CHANGE_SHADERS` in src/rules.h, two instructions in the library cache on the VM's disk). Recovery doesn't have that framework, Core Image calls into it without looking, and the service that makes icons crashed in 11.0.1 to 11.2.3. The answer is "no" now, as on a card that the framework doesn't support, and Core Image uses its own shaders. The other way, to put the framework on the disk, would add another library of another system. Not with `UVM_VMM_SECURE=1`.
  - **A shared picture's memory is counted once** (`find_counted_twice` in src/loader.c, one instruction in the kernel's memory). Apple's driver in macOS 11 adds it twice and takes it off once, and at a third of the VM's memory it refuses all work, so all windows stay empty. macOS 27.3.1's driver counts once. More memory for the VM would only put it off. `CARD_COUNT=apple` leaves Apple's way, and so does `UVM_VMM_SECURE=1`.
  - **A wrong pointer signature ends one program in macOS 11, not the system** (`wrong_signature_ends_program` in `old/place.c`, two bytes). Processors with FEAT_FPAC raise an exception for it that these kernels stop at. Apple's own later kernels end the program. For all starts of macOS 11, with or without the card. `UVM_SIGNATURES=stop` leaves Apple's way.
  - **Two libraries as files instead of the full library cache.** The cache is 1.8 GB more on each disk and in the download; the files are 0.4 MB, out of 57 to 77 MB that have to be read.
  - **A folder of its own for the starts with these drivers.** With one folder, turning them off would leave a kernel with another release's drivers behind, or make kernel and disk anew at each change.
  - **11.3's and 11.3.1's own device tree lists the card and its mapper** (`old/own_tree.c`) with the addresses, interrupts (two numbers each, the second 0) and roles of Apple's tree for a VM of 12.0.1. Those two releases have the kernel for VMs, but no tree for one.
  - **A list with the SHA-256 of each finished file.** They're Apple's files in a form that Apple never shipped, so Apple's signature can't cover them.
  - **`dot-pitch` in the card's node of the device tree** (`arm-io/gfx`, pixels per inch, 254) when the Mac's screen has two pixels for each point. Without it the driver answers `kIOReturnNotFound` and the windows are half their size. No other way to tell it worked. Two pixels for each point only with the card: drawn by the processors they cost four times the time for scrolling.
- **macOS 11's start disk is a disk, not memory** (`ROOT=disk`, `WRITES=/dev/null`, `ROOM=512`, after 0.0.62). In memory it's `md0`, and Apple's `storagekitd` ends on a name shorter than `disk0`. Its changes go to a file that's deleted as soon as it's open.
- **fontd runs in macOS 11** (`com.apple.xtyped` in recovery). Safari's program for pages can't open fonts itself there and showed question marks. 12 and later draw letters without it.
- **The VM's processors are made one after the other.** Made all at once, the numbers of their interrupt parts went to them in any order, and 11.3's kernel, which sends itself an interrupt early and waits for it, stopped in about 1 of 45 starts. 200 of 200 afterwards.
- **11.7.11's graphics bundle and full library cache came from the same release's full system** in the tries before 0.0.67. Now it's the bundle and two files out of the cache, see above.
- **No rules of ours for sandboxes in macOS 11** (`UVM_RULES=0`): `guest/rules.c` is made for the form of 12 and later.
- **libdispatch before macOS 13 gets Apple's own cure from 13.0** (`CHANGE_ORDER` in `src/rules.h`): `ldadd` becomes `ldadda` in `_dispatch_worker_thread2`, one bit, found by the five instructions around it, which stand once in the library cache of each release from 11.0.1 to 12.6.1. Without it a worker that arrives and a sender of work can miss each other, and the work waits for ever: the window server of 11.0.1 and 11.3 froze after 1 to 3 s of scrolling with 2 to 6 processors. The page's checksum and the cache's are renewed, so it also runs with `PAGE_CHECKS=on`. It is made when the app makes the disk and costs a start nothing. `UVM_VMM_SECURE=1` keeps Apple's file and gives 11.0 to 11.3 eight processors, with which it wasn't seen.
- **The key store of Apple's chips is in 11.0.1's to 11.2.3's kernel** (`drivers-keys-11.0.txt`): Safari ends without it. Terminal starts as fast with it (2247, 2282, 2303 ms against 3031, 2294, 2333).
- **`/Library/Keychains/SupplementalsAssets`** is made with the other folders at the start (`guest/task.c`): 11.2.3's trustd ends without it and may not make it.
- **An experiment session refuses new downloads once its folder is 90 % full** (`src/lab-room.h`). The hard limits stay and end everything as before. A session ended by itself in the night of 28 December, probably at such a limit, just after 14 GB of copies had been made for a test that could load more. The one who works in it can't read the log from inside, but sees the refused download ("507") while there's still time to delete.

## 0.0.46

**Experiments on this Mac may use 192 GB instead of 128.** The owner's own choice on 28 December 2026, so that a night's work doesn't end at the limit again: one full macOS needs 20 GB for its disk and up to 38 while it's made, beside the older versions that are there. The 16 GB that stay free, the memory limit and the end of downloads at 90 % (now about 173 GB) stay as they were.

## 0.0.47

**Experiments on this Mac may use 256 GB instead of 192, for good.** The owner's own choice on 28 December 2026, after a session had ended at the limit once more. The files weren't the cause: the app counts every name of a file in full, and the experiments' own scripts counted a file with two names once, so they were 35 GB behind.

**Above 90 % the app ends what the session started, but not the session** (`room_ends_programs` in `src/lab-room.h`). The hard limit takes the connection with it, and then only the Mac's owner can open the next one. Ending just the programs stops whatever is growing and leaves a way in to delete. It happens once, and again after each fiftieth of the limit on top, so that a command that deletes isn't ended too. A session that opens with a nearly full folder ends nothing at first, since what begins there is most likely the deletion. Each new command is told on its standard error.

**A session may ask Apple's signing service** (`gs.apple.com`, that name only, https only). In macOS 26 the part of launchd that prepares the system, `libignition`, looks in the Preboot volume for the ticket that Apple's installer gets for a machine, and without it the system's libraries aren't found. (27.3.1 starts without a ticket.) A ticket belongs to one kind of board and chip and one number. Ours names the VM's, `vma2macosap`, and a number that we made up, so nothing of the Mac goes into the request. Apple signs only its current releases, so the ticket has to be kept with the disk that it was asked for. Its test found that the proxy also took a request for another port of an allowed server, and connected it to 443 all the same. Now it refuses one.

**The folder's size is what its files take on the disk** (`src/lab-count.c`). Until 0.0.46 each name and each copy counted in full, so a 17 GB disk image and its APFS copy counted 34 GB, though the copy takes nothing until it's changed. A file with several names now counts once. For files that share blocks, macOS says where each piece lies on the disk (`F_LOG2PHYS_EXT`), and a place counts once however many files use it. The first try went by the copies' common number (`ATTR_CMNEXT_CLONEID`), but a copy gets another number with its first change, which is just our usual case. `ATTR_CMNEXT_PRIVATESIZE` tells which files share anything at all, so only those are looked into. Whatever macOS doesn't tell counts in full. `test/test_lab_count_mac.c` compares the count with the disk's own free space.

**Three more of Apple's servers**: `osrecovery.apple.com` and `oscdn.apple.com` have the recoveries of macOS 10.9 to 10.12, `gs.apple.com` see above. `oscdn.apple.com` answers by http alone, so port 80 is open for it and for no other, and what comes from there is used only after a check of Apple's signature.

## Graphics memory: only what the card changed goes back

A program can lend its own memory to the graphics card (`newBufferWithBytesNoCopy`), as "shared" or as "managed". On a Mac with Apple silicon both are the same memory. Apple's framework for the virtual card treats them differently: a managed buffer gets a copy on the Mac (`PGPrivateBufferResource`). It's filled from the guest's pages before use and written back afterwards, both in whole pages of 16 KB.

**The fault.** The last page of such a buffer often holds other blocks of the same program too. What the program writes there between fetching and writing back is overwritten with old values. macOS 27's icon service lends every icon this way: damaged free lists, damaged pointers, 1 to 7 crashes in four redraws. Any program can be hit.

**Shown** by `lab-tools/lend.m`, which lends heap blocks, lets the card paint and writes next to them all the time: about 20,000 lost writes in 420 paintings within a second. As "shared" none in 30,000. In the icon service itself, 19 write-backs: always the same pages as at the fetch, in 15 of them 16 to 4,652 bytes changed by the service meanwhile.

**What we do** (`gfx/gfx.m`, in our own process, no file of Apple's changes): such a buffer of up to 16 MB copies with a compute pass of its own. The framework asks each resource whether it does (`needsComputePaging`), since some textures do so already. The pass keeps what was fetched. On the way back only bytes that differ from it are written. A page is written whole only if the guest has put another one in its place since the fetch. The Mac says so exactly: for each page we note which part of the VM's memory lies behind its address (`mach_vm_region_recurse`), at the fetch and again on the way back.

**What it costs:** the kept copy, once more the size of each such buffer. Painting takes about as long as before in our test (1,870 to 1,930 paintings a second of 100 x 100 points, before 1,890 to 2,000).

**Off** with `UVM_GFX_PAGES=1`. If the framework doesn't look as we know it, it stays as Apple made it, and the log says so.

**Tried and rejected: telling a replaced page by its content** (half of it or more changed, or all zero). It held in 20 redraws of all icons, but under the app tests the icon service still crashed six times in the first three minutes: a program changes half a page by itself too.

**Tried and rejected: no copy at all,** by making the shared kind of buffer (`PGSharedBufferResource`) out of managed ones. It passed the small test, was 25 to 60 % faster and drew all icons. Under real apps the guest's kernel panicked within a minute, in 3 of 4 starts (`pmap_page_protect: bad pve entry`, a damaged compressed page): between two uses the guest gives those pages to others, and the card still wrote to them.

Not looked at: whether Apple's own virtual machines have the fault. They use the same framework, with the card in a process of its own.

## Graphics memory: pictures follow the memory that they lie in

Small texts and icons (menu bar, side bars, dialogs) are often drawn by a program into its own memory. The window server lends that memory to the card as "shared" and makes a texture out of the buffer, so the card reads the picture straight out of the guest's memory.

**The fault.** When a buffer isn't used for a while, the guest tells the card to let go of it and may move its pages. At the next use Apple's framework makes the buffer anew at the new place (`ensurePhysical` of `PGSharedBufferResource`). The texture that was made of the old buffer stays, and reads the old place, which belongs to something else by then: noise or nothing in place of texts. In the full 27.3.1, after opening Finder and Siri twice, 13 of 14 starts had it, with one processor or eight, with and without our other changes. Not only reading: if the card draws into such a texture, it writes over memory of others. We haven't seen that happen.

**Shown** by a log of all shared buffers and the textures made of them. In one start 6 of 64 buffers that were let go came back at another place. The textures in five of them had the sizes of just the menu bar items that were noise in that start's picture (64 x 56 the magnifier, 145 x 60 the first menu, 28 x 28 the switches).

**What we do** (`gfx/gfx.m`, in our own process): we remember which textures were made of which buffer. If a buffer comes back at another place, its textures are made anew there, with the same format, offset and row length, and take the old ones' place. The place is told by `mach_vm_region_recurse`, as above.

**Off** with `UVM_GFX_MOVED=1`.

**Not covered:** a second view of such a texture (`newTextureViewWithPixelFormat`). None was seen.

## Rosetta: two registers left out, one switched less often

29 December 2026. **Change:** in the kernel's memory, the ten accesses to `S3_6_C15_C8_3` and `S3_6_C15_C2_5` are replaced (reads give 0, writes do nothing), and `ACTLR_EL1`'s bit for Intel's memory order changes only
when a processor goes back to a program of the other kind. **Why:** Hypervisor.framework gives a VM like ours neither register, so the first Intel program ended the kernel, and each switch of the order costs 0.8 us.
**What it costs:** the flag AF of Intel programs is always 0. ARM programs aren't touched: a system call takes 89 ns against 87 to 88 before. **Way back:** `UVM_OWN_REGISTERS=1`, `UVM_ORDER_EACH_TIME=1`. All of it is in [rosetta.md](rosetta.md).

## The first write to a fresh copy of a disk, done ahead (after 0.0.58)

A VM gets a fresh copy of its disk at each start, a clone that takes APFS no time and no room. **The first write to such a copy costs 115 to 130 ms**, wherever in the file it goes, for a file of 40 GB with 2 GB in it. The ones after it take 0.01 to 0.1 ms. Measured on the Mac itself with a small program, without a VM, three copies.

macOS writes for the first time about 0.35 s after its start and waits for the answer, and so does everything after it. So `vmm/hv/src/lib/first_write.c` writes the last 32 bytes of that file once more at the moment the disk is attached, on a thread of its own, while the kernel is still starting. They say which disk the file belongs to and never change, so no write of the VM's can be lost.

| All of 27.3.1, one app | first command | Calculator's picture |
|---|---|---|
| Apple's file system pays when macOS writes | 0.84 s (0.83 to 0.86) | 3.06 s (3.04 to 3.07) |
| paid ahead | **0.76 s** (0.75 to 0.78) | **2.97 s** (2.96 to 3.00) |

Four starts each in turns, load 8 to 9, with another VM at work. It counts for every version whose writes go to a copied file; a Recovery that throws its writes away has none. `UVM_FIRST_WRITE=late` switches it off.

## Rosetta's flag PF is worked out, since a VM doesn't get it from the processor

29 December 2026. **Change:** the emptied check of signed pages puts right how Apple's translated Intel libraries fetch PF after a floating-point comparison, in memory, for macOS 27, and `uvm-rosetta` changes the VM's own copies of Rosetta's two translators
so that they work PF out. **Why:** without it NaN equals every number in each Intel program, without a word. **Why there:** the flag comes from the processor, in a mode that the hypervisor keeps from a VM, so only the translation can make up for it.
**Not taken:** translating Apple's libraries again (3 GB for each release, and minutes), and a trap at each comparison (some microseconds each). **Costs:** nothing that shows, neither at a start nor in a loop. **Off:** `UVM_NAN=0`, and with the page checks on.
**Checked by:** `test/test_compared.c`, `rig/x86/parity.c` and `flags.c`, and Project Malum's four programs. Only 27.3.1's Rosetta was tried: a translator that looks different stays as it is, and `uvm-rosetta` says so.
