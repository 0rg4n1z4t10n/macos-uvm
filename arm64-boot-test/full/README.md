# Full macOS: what each version is started with

`src/loader.c` and `src/image.m` read these from the environment. They're lab switches: nothing is set unless it's asked for.

| Switch | What it does | Versions |
|---|---|---|
| `UVM_FULL="PREBOOT GROUP SYSTEM"` | the three volumes' UUIDs go to `/chosen`, and what names recovery goes | all |
| `UVM_MATCH=1`, `UVM_BOOT_GROUP=1`, `UVM_SNAPSHOT=NAME` | the system is found by its volume, `boot-uuid` is the group's, the sealed snapshot's name | all |
| `UVM_BLOB=FILE` | 48 bytes of our own and Apple's 208 bytes of the `SystemVolume` part, so that the kernel checks the volume itself | all |
| `UVM_SPIH=FILE` | SHA-384 of the ticket for the library images, as `/chosen/asmb` `lp-spih` | 13 |
| `UVM_TRUST=FILE:FILE` | more lists of trusted programs | all |
| `UVM_WORDS=ADDRESS:WORD,...` | words of the kernel in memory, each printed with what stood there | 13, 12 |
| `UVM_NONE=1` in place of `UVM_MATCH`, `UVM_BOOT_GROUP` and `UVM_SNAPSHOT` | the root is found by `boot-uuid`, the system volume's own. `/` is then the sealed snapshot, as on a Mac | 11: started in 11.7.11, `full.m` sets it for all |
| `UVM_RULES=0` | the prepared sandbox rules of recovery stay out | 11.7.11 |
| `UVM_HOST_TIME=0` | the kernel's clock isn't answered by the VM program: the date is 1970 until the network sets it | 11 |

Four changes for 11 are made by the loader itself when `UVM_FULL` is set. Each finds its place by the kernel's own symbol names or texts, so none needs an address: the disk counts as built in (Apple's kernel starts only from such a disk), the clock comes from the VM program, `IOResourceMatch` waits for `IOKit` in place of a settings store (`IONVRAM`), and `AppleImage4` goes on without the chip's own cipher.

The words, by build. An address counts only for that build.

| Build | Words | Why |
|---|---|---|
| 13.6 (22G120) | `0xfffffe0008746a14:aa1f03e1,0xfffffe0008746a18:97ec6305` | `AppleImage4` publishes the resource `IONVRAM` itself, since no driver of a settings store does here. Without it apfs gives up on `AppleImage4` and setting a password hangs |
| 12.6.1 (21G217) | `0xfffffe00081e79cc:aa1f03e1,0xfffffe00081e79d0:97ed2ff8,0xfffffe00081e79ec:92800001` | the same. The kernel's text also needs `AppleImage4`'s `IOResourceMatch` as `IOKit` in place of `IONVRAM` (same length, two spaces after the tag) |
| 12.6.1 (21G217) | `0xfffffe0007cd421c:1400004b` | disks other than the root's stay visible to programs (`IOService::doServiceMatch`). Without it launchd's first step doesn't find the helper volumes |

### How a disk of macOS 11 is made

`UVM_FULL_11=1` lets `uvm-boot-test full get VERSION` make one. Written on 1 January 2027 for the 13 releases that Apple offers as one image (11.0.1 to 11.6), not started yet.

- **The parts** come from the image's entry for the first Apple silicon Mac (`j274ap`), since macOS 11's images know no virtual machine, apart from 11.3's.
- **The kernel** is the one that the recovery system of that release starts with, with the same graphics driver joined to it.
- **The seal** is made by 27.3.1's tools and compared with Apple's hash, as they did for 11.3.
- **The helper's disk** is one for all of macOS 11. Its container comes from `newfs_apfs` on the system volume just made, run in 27.3.1's recovery, because macOS 11 can't read a container that 27.3.1 made. The volumes in it are still added by 27.3.1.
- **The user** is made with `dscl`, since `sysadminctl` never ends there.
- **Before 11.4** the system has no Metal file for the card. It goes to `/Library/GPUBundles` on the Data volume, so that the system volume keeps Apple's seal. Programs look for a card's driver there and in `/System/Library/Extensions` (`libsystem_sandbox` names both), and the sandbox rules let them read both.

11.6.1 to 11.7.11 exist only as updates, file by file. Their system volume has to be put together first, and for 11.7.11 that gave another total than Apple's ([broken.md](../../docs/apple-silicon/broken.md)).

## What makes the start faster

Measured on an M5 Max, 28 December 2026.

| Change | Before | After |
|---|---|---|
| Our agent's job file lies in `/Library/Apple/System/Library/LaunchDaemons`. Since macOS 13 what lies in `/Library/LaunchDaemons` waits for the list of background items | first command on 13.6 after 2.27 to 3.19 s, on 27.3.1 after about 2 s | 0.62 to 0.64 s (3 starts), 1.0 s (16 starts) |
| Eight processors, where the Mac has as many | Dock on 13.6 after 2.84 to 3.05 s | 2.35 to 2.59 s |
| The clock driver finds its device and gives further network cards no second to come. `CLOCK_WAIT=on` or `UVM_VMM_SECURE=1` brings the wait back | Dock on 27.3.1 after 5.0 s, the desktop's first picture after 6.8 s (medians of 8) | 3.8 s and 5.8 s |

## A single app

`full open VERSION APP` opens the app alone, without the desktop, where the version's row in `full.m` says so (27.3.1), and on the desktop elsewhere. The first time makes `alone-4.img` out of the desktop's disk with [one-app](one-app/README.md); the desktop's own disk stays as it is.

## Without a window

`full run VERSION COMMAND` and `full trial VERSION [ROUNDS]` start it without a login and, if `UVM_LEAVE_OUT` says so, without `runningboardd`, `tccd`, `sandboxd` or `powerd` ([full-macos.md](../../docs/apple-silicon/full-macos.md#without-a-window-four-services-that-can-stay-out)). `without.h` is the Mac's side, `without.sh` the VM's. Checked on Linux by `test/without.sh`, not run on a Mac yet.
