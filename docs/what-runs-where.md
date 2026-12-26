# What runs where, and why

Measured from every GitHub Actions run of this repository between 2026-12-23 00:50Z and 2026-12-24 04:02Z: 211 Mac jobs, 52 hours of Mac time.

## The rule

- **Mac:** anything that boots macOS or measures time on Hypervisor.framework. Apple's licence (section 2J) keeps macOS on Apple computers.
- **Linux:** everything else. No Apple kernel, kext, recovery file or SDK goes on a Linux runner. Our own build of Apple's published kernel source may.

| Work | Where |
|---|---|
| Syntax, missing files, C compiled for macOS (`vmm/ci/check.sh`) | Linux, before any Mac job of `vmm.yml` |
| Firmware, OpenCore, edk2 variants | Linux |
| Portable Swift core, registry round trip, Go runner | Linux |
| uvm-vmm's devices, our own kernel | Linux with KVM (separate work, in progress) |
| The test app for Apple silicon, its signature and DMG | Linux |
| uvm in Swift, its PKG | Mac; plan for Linux in `pkg-on-linux.md` |
| Booting macOS, boot times, Xcode | Mac |

## Where Mac time goes

| | Hours |
|---|---|
| Live sessions (one Mac runs scripts as they are pushed) | 15 |
| One-shot boots of uvm-vmm, QEMU and Virtualization.framework | 14 |
| macOS version tests | 18 |
| CI and releases | 4 |

- **Waiting costs as much as working.** Mac jobs waited 48 hours in total for a runner (median 8 minutes, one in ten over 34). 43 of those hours passed while fewer than five of our Macs were running, so the shortage is GitHub's supply of `macos-15-intel`, not our limit of five. `macos-26-intel` isn't clearly quicker: the first six jobs there waited 0.7, 3.4, 4.2, 16.2, 16.8 and 41.8 minutes.
- **Live sessions sit idle.** In the seven sessions with a complete record, scripts ran for 203 of 295 minutes.
- **Building uvm-vmm is cheap:** 25 to 60 seconds a session. A binary linked on Linux works in principle (`KEEP=DIR vmm/ci/check.sh vmm/hv/Makefile`), but it comes from another compiler than the one we ship, so timings should not use it.

## What can still leave the Macs

From the 154 Mac jobs between 24 December 15:38 and 25 December 04:00 UTC: 1,706 minutes, 1,347 of them in 73 live sessions. A session's try on one Mac takes about 14 minutes: 1 to check out and build, 3 to 4 until the first VM starts, some 3 with VMs, and 5 after the Mac was lost. Biggest saving first.

| What | Minutes in those 12 hours | Where it goes |
|---|---|---|
| Lost Macs that kept their place while we waited for a sign of life | 147, for the 28 that the watches logged | done: 120 s, not 300 (`mac_desk.py`). About 90 minutes less |
| The base disk, made from Apple's recovery image on each new Mac: 47 to 190 s a time, median about 85, plus copying and converting the image | about 200, estimated from 60 such disks and the time before the first VM | stays on the Mac, see below. Made faster there, on one Mac 34 to 55 s in place of 78 to 153: test sessions make no hashes of Apple's files (`vmm/hostbase/build/no-sums`; they took 24 to 77 s), four threads copy, and Apple's image is converted where it lies (6 s, not 14). The disk's bytes are the same (runs of `vmm/ci/checks/001.sh` and `003.sh`) |
| Building uvm-vmm in 72 sessions, 33 s each | 39 | done: the same Mac-made build is kept in GitHub's cache (`mac-session.yml`) |
| The PKG's builds for both processors, one after the other | about 35 of 60 | stays, needs Apple's SDK. Side by side 153 s, one after the other 247 (`vmm/ci/checks/002.sh`): patch for the uvm tool's branch |
| Swift tests on the Mac in every packaging run, 200 s | 25 | the portable part already runs on Linux. The Mac needs them once before a release |
| Go, the runner service and the OpenCore images for the PKG | about 15 | Linux: patch for the uvm tool's branch (`scripts/package-parts.sh`) |
| Installing QEMU for the Apple silicon rig, 194 to 258 s a session | about 15 | cache: patch for that branch |
| "Build uvm-vmm and boot bhyve UEFI" at every push under `vmm/` | 15, and a place in the line each time | gone: `vmm.yml` starts from start files only. The VMM's tests on Linux cover it |

**Why Apple's files aren't prepared on Linux.** Reading them there for facts is fine, and the versions stream does it. But a disk made on Linux would have to be handed to a Mac through GitHub's artifacts or cache, and in a public repository others can fetch those. No Apple file goes there.
The same rules out keeping a finished base disk between Mac sessions.

**What only a Mac can do:** start macOS or Apple's kernel, also under emulation; compile against Apple's SDK; sign; `hdiutil` and APFS; and every timing.

## Checks before a Mac job

    vmm/ci/check.sh                     # everything, about 3 s after the first run
    vmm/ci/check.sh vmm/live/140.sh     # one script, under 1 s: before each push to a live session
    vmm/ci/check.sh -C DIR              # another checkout

`.github/workflows/linux-checks.yml` runs it on every push (27 s) and other workflows can call it: add a job with `uses: ./.github/workflows/linux-checks.yml` and name it in the Mac job's `needs`. `[no check]` in the commit message gets a push past a wrong finding. A push with `[skip ci]` isn't checked on GitHub, so run the script first.

Replayed over the history, it finds the compile errors behind two failed live scripts and a missing folder that spoiled timed boots in four sessions. It can't find what only shows when a guest runs.

## Macs that went silent

Times are UTC. "Last log" is the last push to the session's log branch. "Confirmed" means GitHub itself ended the job with "The hosted runner lost communication with the server", which it does about 44 minutes after the last sign of life; the others we cancelled before that. Free memory is macOS's count of free pages in the last heartbeat (one a minute; the first sessions had none). No session had compressed memory.

| Run | Runner | Started | Last log | Minutes | VM starts | At the end | Free MB | Confirmed |
|---|---|---|---|---|---|---|---|---|
| 51436464895 live | 15 | 12-23 21:17 | 21:21 | 5 | 0 | first VM starting | | no |
| 51443523463 live | 15 | 12-23 21:40 | 21:45 | 5 | 2 | VM starting | | no |
| 51446616445 live | 15 | 12-23 22:15 | 00:01 | 106 | 8 | VM booting | | no |
| 51470727310 live | 15 | 12-24 00:39 | 01:45 | 66 | 10 | VM work | | no |
| 51471753116 xcode | 15 | 00:19 | 02:38 | 139 | 8 | idle after a script; silent some time before 02:54 | | no |
| 51491573145 live | 15 | 02:42 | 04:13 | 91 | 42 | between VMs | 4434 | no |
| 51492636208 live | 15 | 02:43 | 02:43 | 1 | 0 | tiny VM writing 256 MB (hvbench) | | no |
| 51491198646 kernel | 15 | 02:43 | 03:10 | 27 | 7 | VM starting | 1125 | no |
| 51494900524 live | 15 | 03:20 | 03:20 | 1 | 0 | compiling and starting hvbench, which starts VMs | | no |
| 51498685485 kernel | 15 | 03:27 | 04:11 | 43 | 23 | VM running | 191 | no |
| 51500144817 live | 15 | 03:36 | 03:41 | 5 | 0 | first VM starting | 1272 | no |
| 51503431346 live | 15 | 04:15 | 04:22 | 7 | 1 | two scripts at once | 2174 | yes |
| 51507815063 kernel | 15 | 04:30 | 05:32 | 63 | 17 | VM running | 88 | yes |
| 51507746677 live | 15 | 04:32 | 04:59 | 27 | 19 | between VMs | 1548 | yes |
| 51527909426 kboot | 15 | 06:36 | 06:39 | 3 | 0 | copying BaseSystem.dmg, no VM so far | 637 | no |
| 51528037137 live | 15 | 06:37 | 06:54 | 16 | 18 | VM running | 201 | no |
| 51527756360 kernel | 15 | 06:57 | 07:35 | 38 | 19 | between VMs | 418 | no |
| 51527792768 live | 15 | 07:01 | 07:09 | 8 | 3 | fourth VM starting | 29 | no |
| 51531191016 kboot | 15 | 07:04 | 07:07 | 3 | 0 | copying BaseSystem.dmg, Spotlight busy, no VM so far | 1905 | no |
| 51532258574 live | 15 | 07:18 | 07:36 | 18 | 19 | one second after a clean VM stop | 2490 | no |
| 51532098847 hosts | **26** | 07:07 | 07:44 | 37 | 17 | VM shutting down | 1098 | yes |
| 51533892240 live | 15 | 07:48 | 07:52 | 4 | 2 | third VM, 9 s in; Spotlight off | 3577 | no |
| 51538120331 kernel | 15 | | 08:05 | | 7 | between stopping one VM and starting the next; Spotlight off | about 1000 | no |
| 51537969821 | 15 | | 08:26 | | | VM idle, about to be stopped | 1300 | no |
| 51541257523 hosts | **26** | 08:13 | 08:15 | 3 | 25 | bare VM starts: firmware only, no disk, network or macOS | 1790 | yes |
| 51540482054 live | 15 | 08:34 | 08:51 | 16 | 17 | macOS VM running, 45 s after its start; Spotlight off | 3658 | no |
| 51544570957 hosts | **26** | 08:37 | 08:38 | 1 | none of ours | `hvstress`: creating and destroying a vCPU, 100 to 200 times, or the step after it | | yes |
| 51547750477 hosts | **26** | 09:00 | 09:01 | 1 | none of ours | `hvstress` with a second VM kept open; no line of it was logged | | no |
| 51556084018 kernel | 15 | 09:42 | 09:52 | 9 | 1 | second VM starting, with vmnet | 940 | no |
| 51555284666 live | 15 | 09:51 | 09:55 | 4 | 0 | hvbench's first VM, one vCPU, writing to 64 MB of fresh memory; the same step as 51492636208 | 3730 | no |
| 51554522371 kboot | 15 | 09:30 | 10:00 | 30 | 16 | 17th VM, 10 s in | 2988 | no |
| 51555284666 live, second Mac | 15 | 10:05 | 10:07 | 2 | 0 | first VM starting (direct boot, 1 GB in 2 MB pages) | | no |

What it shows so far:

- **Others see it too, without any of our code.** The Lima project measured it on GitHub's Intel Macs with QEMU ([lima-vm/lima#5707](https://github.com/lima-vm/lima/pull/5707), read in a copy from November 2026): two VMs at once lost the runner in 15 of 24 jobs, one VM in none of 7; VM size and networking made no difference. The runners are virtual machines themselves, and GitHub gives no guarantee for VMs inside them.
- **Our VMM isn't needed.** `vmm/tools/hvstress.c` repeats one step of a VM's life at a time. Creating VMs and mapping memory, 200 times each, did no harm. The Mac went silent at the next step, creating vCPUs, or at the one after, running guest code. One run so far.
- **A bare VM is enough.** The VMs of 51541257523 had 1 GB, ran for about two seconds each, and nothing else ran beside them.
- **It isn't only our logging.** GitHub confirmed all six cases that nobody cancelled early.
- **macOS 26 doesn't prevent it.** Both sessions there went silent, after 17 and 25 VM starts.
- **Counted again on 26 December, for 152 Macs: the risk isn't the same for each start.** It is 1.5 % up to the 9th VM and 39 % from the 17th, so a Mac wears out ([silent-macs.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/host-base-i8co8m/docs/silent-macs.md)). At most 12 VMs on one Mac; `vmm/ci/starts.sh` counts them and the session goes on with a new Mac. The next point was written before that.
- **It follows VM starts, not time.** Sessions that start many VMs lose the Mac about once in 13 starts (20 losses in 267 starts). The Xcode and runner sessions copy far more data and run for hours, but start few VMs: one loss in about six hours and 18 starts, which is about what 1 in 13 predicts.
- **Two cases don't fit yet.** 51527909426 and 51531191016 were last seen copying a file, before any VM. Their logs only have one sign of life a minute, so a VM may have started unseen.
- **Pairs look like chance.** Three pairs fell within three minutes of each other, where 24 losses in 1152 session minutes would give about two by chance. `vmm/hosts/whoami.sh` prints what identifies the host, to check for shared machines.
- **Not free memory:** 29 MB to 4.4 GB at the end.

**Until a cause or a way round is found:** one VM at a time, the next one only after the old process is gone, results saved after every boot, the most important boots first. Keeping a second VM open does not help.

## GitHub's own programs on its Macs

Some of a Mac's time goes to programs that are neither ours nor macOS's. We only record them, and never stop them.

| Program | What it is | Seen |
|---|---|---|
| `provjobd…`, under `hosted-compute-agent` | belongs to GitHub's own agent that runs the job | among the five busiest programs on 66 of 104 Macs, middle 8 %, up to 56 % of one processor |
| `ankaupd.sh`, with `diskutil info` under it | an updater of Anka, the software in which GitHub's Macs run as VMs | on two Macs of the Xcode sessions, by name (`007.log` on 51430721232-xcode, `763.log` on 51729042549-xcode). `diskutil info` or a `diskutil` just ended was among the five busiest on 5 of 104 Macs, up to 19 %, at moments when none of our scripts should have asked. The Xcode thread saw it take most of a processor on one Mac |
| `diskarbitrationd`, `storagekitd` | macOS's disk services, which answer `diskutil` | among the five busiest on 5 and 6 of 104 |

Each figure is one look, the last heartbeat that a session pushed (`heartbeat.txt` on the `vmm-logs` branches), and `ps` counts there only what a process used itself in its last moments. A script such as `ankaupd.sh` does its work in short-lived
children, so it reads as 0 % while they keep a processor busy. So these figures are too low for it, and say little about how many Macs have it.

`vmm/hosts/others.py` therefore counts the ended children too. `live.sh` writes its line into `ready.txt` at a session's start, and into `others.txt` once a minute, with the time. A slow start can then be compared with the minute it ran in.
Tried on one Mac (`004.log` on 51789207154-checks): a busy loop of 5 s and an ended child of 3 s read as 4.5 and 3.0 s, and a call takes 0.13 s. Launchd starts `ankaupd.sh` anew each time, for 10 s or less there, so a look a minute misses most of its runs.
What they use shows up under "launchd and ended", with that of all other services that ended in that minute.

**A fresh Mac is busy with itself.** On that Mac, 1.5 to 2.5 minutes after its start, Spotlight's `mds_stores` and `mds` took 0.8 to 1.2 processors, eight `mdworker_shared` for a while as much again, and `trustd` 0.4 to 0.5, of four in all. Sessions that call
`get-basesystem.sh` switch Spotlight's index off; anything timed before that, or without it, competes with it.

## Mac sessions that survive a lost Mac

A workflow that calls `mac-session.yml` gets all of this; the scripts stay as they are.

- **Two asks, one Mac:** GitHub starts jobs in no particular order, so the session asks for two Macs, keeps the first (`claim.sh`), and the second ends within seconds. `labels:` says which kinds.
- **A lost Mac is noticed in two minutes, not 45:** the Mac desk (`session-watch.yml`, `vmm/ci/mac_desk.py`), one job on Linux for all branches, watches the sessions' log branches, ends a run that goes silent for 120 s and starts it
  again, five times at most. Xcode's sessions have 200 s. In 23 sessions of 24 and 25 December the longest pause of a healthy one was 89 s among 5,867. It does the same for a run that GitHub gave up on before any Mac was free.
- **The next Mac carries on:** `live.sh` takes over the logs so far and runs the script that was cut off again. If later scripts need what an earlier one made (a disk, a build), name those scripts in the start file: `setup="014 016"`. The cut-off script's log is kept as `NNN-lost1.log`.
- **One VM at a time:** `vm-up.sh` and `vmm-boot.sh` wait for the last VM to be gone, and refuse to start a second one (`onevm` in `stopvmm.sh`).
- **Say `stop`** in a last script when the work is done, so the Mac goes back at once.

First real use, 2026-12-24: three Macs were lost between 09:52 and 10:00 UTC. Each run was ended five to six minutes after the last log and started again, and had a new Mac 3 to 9 minutes later. One session (51555284666) went on to its third Mac by itself, skipped the experiment that had cost it two, and finished four more scripts there in ten minutes. One failed, because GitHub can refuse a job's token a ref to a commit whose workflow files are no longer on any branch; `claim.sh` now points its ref at the default branch. The third was started anew by hand.

Waits with two asks, 11 starts from 07:41 to 10:20 UTC: 2.5 to 25 minutes, median 8.3. That's far from the 2.3 minutes the simulation on older waits gave, and no better than the median of single asks before (8), though the hours differ. What it does avoid is the long tail: two spares were still waiting after 32 and 36 minutes, one of them until GitHub gave it up. Spares that got a Mac held it for 10 to 13 seconds.

`vmm/ci/test-session.sh` tests the carrying on without a Mac. `watch-selftest.yml` tests the watching on GitHub, also without one.

## Whose turn it is

GitHub runs twenty of our jobs at once, five of them on Macs. `mac-turn.yml` stands before each job that needs a Mac, `mac-session.yml` calls it by itself, and `stream:` names who asks. The order is the list `ORDER` in `mac_desk.py`.

- Seven sessions may run or wait at GitHub, as finding a Mac takes some ten minutes. The others wait with us, the first in the order first. Who has waited two hours (half an hour until 26 December) goes ahead of all that haven't, so the order holds and nobody waits forever.
- Each kind of Mac has its own line: seven for `macos-15-intel`, five for any other, such as `macos-26-intel`. A run that asks for two kinds waits until both have room, so ask for them in separate workflows.
- **Somebody can be put first.** `vmm/ci/mac-first` on `claude/project-thread-jbhtcc` names streams, runs or workflow files, one a line, the first line first. Each desk reads it from there at every step, so a change needs only a push of that file.
- **Streams on hold get no Mac.** A `hold` line in the same file names them. Their runs end before they ask, and the desk starts them again when the line goes; a run that has a line of its own there still gets one.
- **Linux first.** The turn waits until the run's jobs on Linux have passed. If one failed, no Mac is asked for.
- **A newer push replaces what waits.** A run that still waits at GitHub for its Mac is ended when a newer push of the same branch and workflow asks for one too. One that has a Mac goes on, and so do releases.
  They need no place in the line, and while one of them waits at GitHub for a Mac, no other run asks for one of that kind. Runs that asked GitHub before stay ahead of them there,
  unless they are taken back: cancel such a run while it has no Mac, and add `back RUN ATTEMPT`. The desk starts it again in its turn, with the time it has waited.
- **A log that the desk doesn't know says nothing.** It takes a Mac for lost only when the session's log branch exists, was written to since the scripts began, and then went silent. Otherwise GitHub has to notice, after some 45 minutes.
- **Nothing is ended for somebody else.** A run that has to wait stops before it asks for a Mac, so that it holds no Linux runner, and reads as cancelled. The desk starts it again when its turn comes. Without a desk it waits in its job.
- To take a waiting run back, delete it, or push a newer one of the same workflow on the same branch: only the newest waits. It takes over the time the older one has waited.
- All branches use the newest rules, whatever version of `mac_desk.py` they carry: both workflows fetch it from `claude/project-thread-jbhtcc`.
- A session started again after a lost Mac keeps its place.
- **A session goes on until the same script has lost five Macs.** Until 25 December, 14:51 UTC, a desk gave a run up after five lost Macs in all, and the watches before it after three. Long sessions lose more than that while they get on well:
  fourteen of the 24 hours before were ended for a lost Mac and not started again, so somebody had to notice.
- **A new desk picks up what the old one left.** It looks for runs of the last three hours that were cancelled when their logs had been silent for two minutes, which is how a desk ends one for a lost Mac, and starts them again.
  So to end a session for good after its Mac was lost, delete the run or push a newer one; cancelling isn't enough. A session that still logs and is cancelled stays so.
- **There is always a next desk.** One ends after 5 h 40 min. If none waits behind it, it starts an earlier one again, which takes over once it has ended.
