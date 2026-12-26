# Notes from the host files stream on chapter 7, and on the silent Macs

25 December, 15:00 to 17:06 UTC. Logs are on `vmm-logs/51794149465-hostbase` unless another branch is named. All on macOS 15.8.3.

## Writing disks without `hdiutil`

- **Why:** a first `uvm build` called `hdiutil` up to six times, and it was suspected of silencing GitHub's Macs. That was wrong, see below, but the change paid off in time.
- **What replaced it:** `hostfs`, which already wrote HFS+, makes the empty disks. An 8 GB disk takes under 1 MB on the Mac. With the base there, a build without steps takes 0.5 to 0.9 s
  (`046.log`, `048.log`).
- **Deleted files:** what a build step deletes must not reach a registry. Before, `uvm` copied the layer's files onto a new disk. Now `hostfs clean` writes zeros over free blocks, the ends of last blocks,
  unused parts of the three file trees and the journal's old entries, in place. It refuses a disk that wasn't unmounted cleanly, and `uvm` falls back to the copy.
- **How it's shown:** Linux writes 3,000 files with a marker in name and contents and deletes them, on a disk of ours and on two of Apple's `newfs_hfs`. No marker is left, the other files are as before, and Apple's
  `fsck_hfs` agrees (run 51810763341). On a Mac: five first builds, no `hdiutil` seen, and Apple's own `fsck_hfs` agrees after writes (`044.log`). Released in 0.0.8.
- **A false alarm:** `fsck.hfsplus -n` of Ubuntu 26.04 calls every disk with a journal corrupt, also one its own `mkfs.hfsplus` has just made. The same package's older build doesn't. The tests let it repair instead and check that
  it changed nothing.
- Two streams wrote the journal's header on the same afternoon without knowing of each other. The first one pushed was kept.

## Apple's services on the host's files

- **`trustd` and `codesign -v`:** with user names in place, `codesign -v` accepts Apple's `ls` and refuses a changed copy (`042.log`).
- **Folders that were missing after the hand-over:** recovery has a program `rc.temporaryDataVolume`, which `launchd` starts and which runs our script of that name with `.sh`. A whole macOS doesn't have it, and `launchd` only
  said "optional boot task not present" (`045.log`). Our script now has that name too: 2 of 2 (`047.log`).
- **`services:` failed six times because of the test, not the product.** Programs from before the hand-over never reach Apple's `launchd`. The test waited for the services in a shell inside the VM, and that shell was from before. `codesign`
  then said "not trusted" for Apple's own `ls` (`046.log`). With the waiting outside, and a new command for each question, 6 of 6 passed (`048.log`). The same mistake had been made twice before, in 035 and 040.

## Silent Macs: `hdiutil` cleared, and a pattern nobody can explain

- At 16:10:37 a Mac went silent within about 7 s of a first `uvm build` that no longer used `hdiutil`. The list of files takes about 30 s before a VM can start, so no VM of that build was running yet.
- Four more logs end at that place: `028-lost2`, `034-lost5` and `034-lost6` on `vmm-logs/51759929634-hostbase`, and `044-lost2`. Sessions 031, 035, 040, 044, 046 and 048 got through it.
- This doesn't fit "making a VM's processors is enough" by itself, though VMs had run on some of those Macs minutes before. Since then a session can push what runs on the Mac about once a second (`beacon` in `vmm/hostbase/ci/lib.sh`). The one
  session recorded so far didn't go silent.
