# 7. A VM from the Mac's own files

24 December 13:00 to 25 December 19:55 UTC. The owner's idea: use the files of the macOS that the Mac runs anyway, instead of a download.

## What we built

The VMM shows the guest an ordinary disk that is only a list. Folders and names are written once, and each block of a file's contents is read from the Mac's own file when the guest asks for it. Nothing is copied: 291,559 files and 23.5 GB of macOS as a start disk, made in about 15 s.

**Ways we turned down:** handing over the Mac's disk itself (the guest could read the owner's files), a shared folder as the start disk (macOS can't start from one), starting from the network (the driver isn't there at that point).

**The disk's format is HFS+**, macOS's older one. It is simple enough to write in one pass without mounting anything, and macOS 15 and 26 still start from it. It turned out faster too, so recovery's base moved to it: 3.55 s against 3.92 (`007.log`).

## What we saw

| Problem | Cause | Fix |
|---|---|---|
| First start 8.30 s against 2.94 for recovery | The Mac's library cache is six times recovery's, in seven files whose names our process 1 didn't know | Sign it for the code only and in two parts, read ahead only what is needed: 1.9 and 2.0 s against 1.8 and 2.0 (`014.log`) |
| "Too many files" | macOS's data volume has the same device number as the system volume, so the list went on into the users' folders | Compare the file system's ID instead |
| Listing took 81 s | Each folder's volume was asked for by its path, by one thread | 32 threads: 15 s. Eight were no faster than one, 29 against 26 |
| Handing over to `launchd` ended the VM | A whole macOS makes `launchd` do all steps of a Mac's start; its disk check fails on a read-only disk, and the kernel stops | `launchd` skips those steps when a folder exists that only recovery has. Process 1 makes it just before the hand-over: 6 of 6 |
| `trustd` ended at once, `codesign -v` hung | Only root may read the file with the system users' names, so the list had left it out | A file with those names and no passwords |
| 21 and 25 of 40 programs killed at the start | The signature in two parts, [chapter 4](04-boot-time.md#a-gain-that-killed-programs) | None in five starts with the kernel change |

One attempted fix was too wide: it would have let changed pages of the library cache through as well. It was dropped, although it cured the symptom.

## Can such an image be shared?

Yes, as a recipe: macOS's version and build, a hash over the names, modes, owners and sizes of its files, and the kernel's hash. Another Mac with the same build makes the same base.

- The first form of that hash held file times, so two Macs would never have agreed. They are left out now.
- Two of GitHub's Macs agreed. An Intel Mac and one with Apple silicon, both on 15.8.3, agreed on 171 of 179 folders; the other eight hold files that Apple ships per kind of processor. A separately installed Intel Mac hasn't been compared.
- An image works only as long as the Mac stays on that build of macOS.

Released in 0.0.8, without `services:`. That part passed 6 of 6 on a Mac later (`048.log`) and waits for a release. Six tries before had failed because of the test: it waited in a shell from before the hand-over, and such programs never reach Apple's `launchd`.

## macOS 26

26 December, from 04:50. It started 15 of 15 times, but slower than recovery: 4.42 against 3.04 s, middle of five each (`050.log`).

- **Why:** the library cache's signature was still in one part there. The VMM looks for one call in the kernel, and on 26.7 the compiler has written that function out in place, so there is no call. Found on Linux by reading the kernel, without starting it.
- **With two parts** the first command came 1 to 2.6 s sooner on three Macs, in 9 of 10 pairs, and later on a very slow fourth, in 3 of 4.
- **Nobody may signal process 1 any more**, root neither, from macOS 26 on. That was how a running VM was asked to hand over to `launchd`. The question now goes to process 1's child: 3 of 3 (`054.log`).

Source: `docs/host-base.md` on `claude/host-base-i8co8m`.
