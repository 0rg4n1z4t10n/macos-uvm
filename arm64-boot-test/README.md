# macOS Boot Test

Starts macOS in a small virtual machine on Hypervisor.framework, with no Apple firmware in between, and times each stage up to the first
command answered inside it. It also shows the recovery system of 19 versions of macOS, 11.0.1 to 27.3.1, in windows of the Mac: any one app that it brings. Why this route:
[docs/apple-silicon-boot.md](../docs/apple-silicon-boot.md).

The guest's system is Apple's recovery system out of the macOS restore image, with our own first process, `uvm-init`, in place of Apple's
`launchd`. For windows, `launchd` takes over with about 40 of its jobs, among them Apple's window server.


## Automatic tests

**Automatic Tests…** opens a window with every release of macOS that could be found, 10.7 to 27.3.1. Pick single ones, a whole major release, the newest of each, or all; the Recovery, all of macOS, or both.
It then starts each by itself, opens each of its apps, looks whether they draw and end, and lets some do a small job. What fails is tried once more: it counts as *unsteady* if it passes then. A run can be stopped and goes on later.
**Show Results** opens the table, **Save Results…** gives one small file to pass on. A release that can't be tested is greyed out, with the reason.

10.7 to 10.15 are for Intel Macs. They run in a VM of their own, which translates their programs (`intel-guests` on the branch named in `app/intel-commit`), and so far only in these tests. They need the file `smc-keys` in this app's
folder in `~/Library/Caches/macos-uvm-boot-test`, with the two values that an Intel Mac's SMC tells its macOS. The app doesn't bring them.

A full system is made in about 26 GB of room when there's no more. With 45 GB more than what has to stay free, its download is kept until the disk is done, so a stopped try goes on after it.

The same without the window: `uvm-boot-test tests plan recovery newest` says what a choice downloads, and `uvm-boot-test tests FOLDER --new both 15 14.6.1` runs it (`recovery`, `full` or `both`, then `all`, `newest`, major releases, releases or
builds). `--go-on` takes up a run that was stopped. The list is `releases.json`; `rig/releases.py` reads the sizes from Apple.

## Pick and start

1. **Pick a version** in the list at the left. It shows what each one downloads, whether it is on this Mac, and what it takes.
2. **Recovery or Full.** The full macOS is there for 27.3.1, 26.6.2, 15.6.1, 14.6.1, 13.6 and 12.6.1. 26.6.2, 14.6.1, 13.6 and 12.6.1 have been through all of it with this app's program so far. Its first start downloads the system from Apple (the size is shown first), makes the disk with Apple's own tools in a VM, checks it against Apple's hash and creates a user "tester" with the password "uvm-tester". Stop at any time: the next start goes on after the last whole step. From macOS 13 on Apple's signing service is asked once for a ticket, with a made-up number for the VM and nothing of your Mac.
3. **Pick what to start:** one app or screen of recovery, or for a full macOS its desktop. The whole Recovery isn't available: its first page asks Apple whether the Mac is activated, which a VM can't answer, and that check stays untouched. The list comes from the version's own files, and before those are here from the table of apps read from Apple's images
   ([docs/apps](../docs/apps)). "Recovery starts it itself" marks screens such as Boot Picker or Share Disk, which recovery opens at the right moment and which may do little alone. They only see the VM's own disks.
   **Test** says "opens" for what was seen to open, and "not tested" for the rest: most of these apps have never been tried here.
4. **Start.** Before anything is downloaded, a question names the size and the free space. A download that is stopped or breaks off goes on from there the next time.

- **Several at once:** each start gets a line of its own with **Stop** and **Show Log**. They share a version's disks, which nothing changes. Each VM takes up to 8 GB of memory.
- **Delete** takes a version's files away, unless a VM or an experiment uses them.
- **Free space:** 16 GB of the disk stay free. A download that would go below waits up to 10 minutes for room and says so, then stops. What it has stays.
- **Closing the window** ends nothing: a click on the Dock brings it back, and the Dock says "remote" while a session is open. Quitting asks first.
- **Beside an experiments session** all of this works as well, see below.

## What it does on the Mac

- **Downloads:** the kernel and what belongs to it (333 MB), and the recovery system (1.3 GB), read out of Apple's
  restore image for macOS 27.3.1, and the recovery system's key from Apple's key server. Nothing before you press a button.
  Safari and Calculator also take Safari and the full system's libraries out of the same image, 2.5 GB more.
- **Disk:** About 5.5 GB in `~/Library/Caches/macos-uvm-boot-test`, and 7.9 GB more with Safari or Calculator. Every other version takes about 2 to 6 GB. **Remove Files** deletes all of it. While the disks are made, the app
  opens Apple's disk images in the temporary folder, read-only, then closes them. Safari's disks need 20 GB of free space while they are made.
- **Time:** Test Drawing takes about 2 minutes, Time Starts at most 12, after the download. Each start has its own time limit. An app opened in the VM ends
  when you quit it there or when you press **Stop**; from the menu **Open in the VM** also by itself after 20 minutes.
- **Permissions:** none, and no administrator password. It needs only the public `com.apple.security.hypervisor` entitlement.
- **Network:** the guest goes online through `gvproxy`, a program in the app that acts like a small router and uses this Mac's connection as
  any program does. It reaches the internet, but not this Mac, its services on localhost or its local network. The report opens captive.apple.com and www.apple.com. Nothing is uploaded.
- **Files:** the guest sees none of this Mac's but a copy of its Calculator app. Its disks are read-only, and what it writes is gone when it ends.
- **Dock menu and minimizing:** a small stand-in for the Dock runs in the guest, since recovery has none. It passes the app's own Dock entries to your Mac's Dock,
  and a minimized window goes there too.
- **Dock:** a VM app gets a small app folder of its own next to the disks, such as `Terminal.app`, with a copy of this program, because the Dock takes
  the name from there. Remove Files deletes it too. Another app that is opened inside the VM gets such a program of its own, and all of them end with the VM.
- **Remote session and experiments:** nothing of them is there or runs until you pick **Remote > Session in the VM…**, see below.
- **Report:** chip, power mode, macOS version, memory size, timings and the guest kernel's log. Copies stay in the same folder as
  `check.txt`, `check-whole.txt`, `report.txt` and one file for each app, with pictures of the guest's screen: `screen.png` as this
  Mac got it, `guest-*.jpg` as the guest sees it.
- **Drawing:** the guest draws on this Mac's GPU through Apple's ParavirtualizedGraphics framework. In Test Drawing a small program in the
  guest draws red in several ways, reads it back, and the report says whether red is red. A small red window may flash for that.

## Buttons

- **Test Drawing** starts the VM once and draws in several ways, before and after the window server's first 35 seconds. Its report is short enough to paste. **Save Whole Report** writes every line to a file.
- **Open in the VM** opens one app. The VM's graphics card runs in our own process, where this Mac's compiled graphics programs can be kept for the next start.
  While the app is in front, its menus are in the Mac's menu bar, and its Dock icon lists its windows. In the whole screen the VM has a menu bar of its own.
- **Open in the VM > In Another macOS** opens Terminal, Disk Utility or the browser of one of fourteen older versions, 11.0.1 to 27.0. The first time it fetches that version's recovery from Apple's server, 1 to 1.6 GB, and makes its disk, 1.6 to 4 GB more.
  Apple has no kernel for a VM in macOS 11's images, except in 11.3's. For the others the app joins one on this Mac, from that release's own kernel and drivers (`old/`).
  Macs' graphics cards need drivers that macOS 11's Recovery lacks. 11.0.1 to 11.3.1 take them from macOS 11.4, and later ones from their own full system. The app says so at each start. It's on by itself, since every release has passed the tests with it, and the tick or `OLD_GRAPHICS=off` turns it off
  ([every file and why](../docs/apple-silicon/graphics-before-11.4.md)).
  Remove Files deletes them too.
- **Open in the VM > Compare Ways to Start Terminal** starts Terminal 24 times in four ways, in turns, and says how long each took from the click to the picture: as boot test 0.0.30 did it, as it is now, now with the graphics card in
  Apple's own process, as boot test 0.0.32 did it. All use the base disk of this version. The first round isn't counted. One more start, as it is now, is watched closely at the end.
- **Remote > Session in the VM…** lets one SSH key into the test VM from outside. **Session in the VM for the Night…** does the same for twelve hours. See below.
- **Time Starts** is the long report with the times of many starts.

## Experiments on this Mac

**Remote > Experiments on This Mac…** lets the same key run programs on this Mac itself, not only in the VM, to try and time new versions of it without a new download each time. It uses the tunnel of the remote session.

- **It starts only by hand**, for 1, 3, 6 or 12 hours, and never by itself or after a restart. While it is on, the window says so in red. **End Session**, quitting the app and the end of the time end it with all that it started, also what hides or
  what belongs to a crashed session.
- **What runs there** is an ordinary program of your user in macOS's sandbox (`src/lab.c` has the rules). It can write to one folder only, `~/Library/Caches/macos-uvm-boot-test/lab`, and read macOS's own files and this app's. It can't read your
  files, keychain, clipboard, camera, microphone, screen or the system's log, open apps, change settings, become administrator, or see this Mac's serial number, addresses or name. Its only network is a few of Apple's servers for downloads, recovery and signing, each by its exact name and for https only (`hosts` in `src/lab.c`). The one exception is `oscdn.apple.com`, which has the recoveries of old releases and answers by http alone: what comes from it is used only after a check of Apple's signature. Requests to these servers carry no account, key or number of this Mac. One of them, `fcs-keys-pub-prod.cdn-apple.com`,
  came with 0.0.39: Apple's recovery images are encrypted from macOS 15 on, and its key server now sends whoever asks for the public key there.
- **It may use** the hypervisor, the graphics card, 256 GB of disk (blocks that copies share, and files with several names, count once), and half of the memory. Whoever passes a limit is ended with all the rest. Above 90 % of the 256 GB the programs of the session are ended once, and again after each 5 GB more. The session stays open, so that files can be deleted, but no new download begins until then. The log says so, and so does each new command.
- **What you download or start in the window is yours, not the session's.** Only `lab` counts for the 256 GB. Of a copy that a session makes of one of your base disks, only what it changes counts. Your VMs run on while a session runs or ends, and its limits
  end only its own programs. It can read two small files that say yes or no: `vm-running`, whether one of your VMs runs, so that it times nothing meanwhile, and `disk-short`.
- **When less than 16 GB of the disk are free**, by your downloads for example, the session is told and gets 10 minutes to delete files of its own. It downloads nothing meanwhile, and whatever makes its folder grow is ended at once. After that all that
  runs in it is ended. It stays open, so that it can still delete.
- **Windows only if you tick the box.** The dialog shows the box and the time as you chose them last. Without windows, a program that would open one ends with a line instead. Then it also sees the names of the apps that run, and which windows are open and where, not what is in them.
- **A session keeps the Mac awake**, on battery down to 20 %, and with windows its display too. That ends with the session. It can't stop the sleep of a closed lid (unless the Mac has power and an external display), of Sleep in the Apple menu or of an empty battery. If the Mac slept, the log says for how long and why.
- **One gap is known.** macOS's sandbox can't stop a program from asking how another program of yours was started, with its arguments and settings, and those sometimes hold passwords or tokens. Nothing of ours asks for that.
- **Before anything opens**, the app tries to break each limit from the inside. If one of them doesn't hold on your Mac, nothing is opened. If only a number of this Mac can be read, like a
  serial number, the app says which kind and asks you; **Cancel** is the default. The same test runs on GitHub's Macs (`test/lab.sh`).
- **The log:** each command shows in the window and in `lab-log.txt` in the app's folder. Text that is sent to a command to read isn't in it.

## Remote session

It lets somebody whom you trust try things inside the test VM while it runs. It goes through a tunnel in your own Cloudflare account, for which the free plan is enough, on a name
of a domain that you have there.

- **Setting it up**, once: type a new name such as `vm.example.com`. The app downloads Cloudflare's program `cloudflared` (20 MB, from its makers' page on GitHub, checked against a
  fixed checksum) and opens Cloudflare's sign-in in your browser, where you pick the domain. Then it makes a tunnel and one DNS entry for that name. A name that exists is refused, and no other entry is
  touched. The certificate from the sign-in, which could change your DNS, is deleted right after that. If Cloudflare can't hand it to the app, your browser may save a `cert.pem`: delete it.
- **Starting it:** the VM starts without a network, and `cloudflared` runs as long as the session. The public key in the box may use it. The first one belongs to the machine on which
  Claude develops this test; paste your own to use the session yourself: `ssh -o ProxyCommand="cloudflared access ssh --hostname vm.example.com" root@vm`.
- **What that key can do:** run commands as root inside the VM, and restart the VM with one of a few fixed settings (`remote_starts` in `src/main.m`), and get pictures of the VM's own windows. The app draws those from its own windows, without recording the screen, so nothing else of the desktop
  can be in them. The VM asks with a single word from a fixed list, and anything else is refused (`src/wish.h`, tested in every build). It can't reach your files, your shell or your network: the
  tunnel ends at a port of the app on this Mac that leads only to the SSH server in the VM, over the VM's vsock, and any other name gets an error 404. That port is open to programs on this Mac too, but the key is needed there as well.
- **What leaves this Mac:** what those commands print, among it pictures of the VM's screen, through Cloudflare. The connection is encrypted from the VM to the other end.
- **What you see:** a red "Remote session open until" with the time, and every command as it comes.
- **Ending it:** **End Session**, quitting the app, two hours, or twelve for the night, by the clock. The tunnel then has no other end.
- **For the night:** a VM that ends by itself comes back after a pause, and not at all once it ended seven times in a row within two minutes. The Mac doesn't go to sleep while it has power
  (`caffeinate -s`), but its display may. With the session that ends too.
- **Files:** `~/Library/Application Support/macos-uvm-boot-test`: `cloudflared`, the tunnel's credentials and the name. **Remove Files** keeps them; **Remove Tunnel**, in the same dialog as the start,
  deletes the tunnel at Cloudflare after another sign-in. `cloudflared` can't delete the DNS entry, so do that in Cloudflare's dashboard. Then the folder can go.

## Signing

The app comes ad hoc signed, and its helper already carries the one entitlement it needs, `com.apple.security.hypervisor`. So
signing is optional. Without it, macOS blocks the first start: allow the app under System Settings, Privacy & Security, Open Anyway.

To sign it with your own certificate, drag the app to Applications, then run the script from the open disk image, whose name ends with the version:

```sh
bash "/Volumes/macOS Boot Test VERSION/sign.sh" "Developer ID Application: …"
```

It signs the helpers, then the app, and checks the result. macOS may still ask once, because the app isn't notarized.

Tested on a GitHub Mac with macOS 15.8.3: with a browser's download mark, macOS shows "Not Opened" with **Done** and **Move to
Trash**. After `xattr -cr "/Applications/macOS Boot Test.app"`, the ad hoc signed app and its helper start without a prompt.

## Kernel changes, in memory only

The kernel asks the hypervisor for its pointer-authentication keys. The public framework refuses, and from macOS 14.1 on the kernel
then waits forever. There are about 19 such calls. The test changes them in the guest's memory, never in a file:

- **Keys for each process**, the usual way since 0.0.32: the calls for the keys of return addresses (B) go to our monitor, so they differ per process, as macOS
  expects. The other keys (A) stay shared by all processes, because the public framework can't separate user keys from the kernel's.
- **Shared keys** (`KEYS=shared`): the wait after each call is removed, and all keys stay the same for every process.
- **Calls that nobody can answer are left out.** For every signed pointer of macOS's libraries the kernel switches to the program's own A keys and back, two calls out of the VM that change nothing
  here. That took 0.65 s of each start of Terminal on a real Mac. `KEY_CALLS=all` leaves them in.

At each start Apple's Image4 driver writes about ten settings and looks every 10 ms whether the write is done, which costs up to 100 ms.
Holding the settings ready beforehand doesn't help, because the driver writes them again each time. The test sets that wait to 0, also in
memory only. The first line of the report keeps the wait, for comparison.

The kernel compares each page of a signed file with its checksum when the page is first read. That check is left out, since the base disk is written by this app and can't be changed by the guest.
`PAGE_CHECKS=on` puts it back. Signatures themselves are checked as before, so a program without a valid one still doesn't start.

With the base on a disk, one branch in the kernel is skipped, also in memory only: the kernel stops for a root disk that Apple hasn't sealed, and
ours is written anew without the parts for real Macs. With the base mapped as a RAM disk nothing needs to change.

The guest's System Integrity Protection is off as well. Each of these can be taken back, see "Protection that is off for speed" in
[docs/apple-silicon/decisions.md](../docs/apple-silicon/decisions.md). None of it touches this Mac's own protection.

## Parts

- `src/loader.c`, `src/dt.c`: unpack and place the kernel, trust cache, device tree, boot arguments and RAM disk.
- `src/own.c`: the disk with our first process, and its entry in the trust cache. `src/ask.c`: runs a command through the guest's agent.
- The devices, the PCI bus among them, are the VMM's: `../vmm/hv/src/modern/` (its tests: `../vmm/hv/tests/modern/`). `guest/`: which commit of `vmm/guest` the first process and agent are built from.
- `src/vmm.c`: the monitor. `src/probe.c`: what this Mac's hypervisor allows. `src/fetch.m`: the download.
- `src/base.m`: the base disk. `src/devices.m`: disks and network. `src/start.m`: `uvm-start`, which the uvm tool will call.
- `gfx/`: the graphics card, on Apple's ParavirtualizedGraphics framework. `window/`: the guest's windows on this Mac.
- `rig/`: starts the same loaded memory under QEMU's emulation on a hosted Mac, which has no hypervisor for guests.
