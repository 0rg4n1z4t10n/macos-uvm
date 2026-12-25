# All of macOS as a base, for any version

A proposal, 2026-12-25. Today a base is Apple's recovery system of a version (`from: recovery:15.0`), or all files of the macOS that the Mac itself runs (`from: host`, see
`docs/host-base.md` on `claude/host-base-i8co8m`). This is about the case between them: **all of macOS, in a version that the Mac doesn't run.**

Marks: **[L]** read from Apple's files on GitHub's Linux machines today (`compat/ci/full-facts.py`, `compat/ci/cryptex-facts.py`, `compat/ci/cache-walk.py`, [run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51804485973)),
**[M]** measured on a Mac, **[E]** expected.

## In short

- **11 to 26: every version, straight from Apple.** The whole update that we take the recovery system from also holds all of macOS as plain files in archives, and we read only the parts for
  Intel. No installer has to run, and no VM either.
- **Cost:** 6.7 to 9.8 GB to download in place of 0.6 to 1.5, and 17 to 26 GB on disk, once per version and Mac. The start stays about the same **[E]**: with all of a
  macOS 15's files it took 1.9 to 2.4 s to the first command, against 1.8 to 2.0 s with recovery on the same Macs **[M]** (host-base.md).
- **10.10 to 10.15, 10.8 and 10.7: the last build of each**, from Apple's installers, 4.5 to 7.7 GB. **10.9: only with an installer that the user has.**
- **Smaller form:** the command line tools with all libraries, 4.9 to 6.1 GB to download and 5 to 9 GB on disk.
- **Suggested order:** 1. one version, 15.8.5, as a trial on a Mac; 2. 11 to 26; 3. 10.x only if somebody needs it.

## What it is good for

Recovery has a fifth of macOS's libraries and leaves out much else: zsh, git's stub, most frameworks' data, the Simulator's services, the apps. Whoever needs those in the VM needs all of macOS. `from: host`
gives that at no cost, but only in the Mac's own build, and the image runs only on Macs with that same build. With a base from Apple's update:

- an image names a macOS once and runs on every Intel Mac, whatever that Mac runs itself;
- a build stays on 15.0 or 14.8.10 while the Macs move on;
- the image still holds none of Apple's files, only the version, the hashes and our own layers. Each Mac gets the files from Apple.

## What it costs

| macOS | Build | Whole update | Read for Intel | Files, without the library cache | Library cache's image | Command line tools only: read | and files |
|---|---|---|---|---|---|---|---|
| 11.0.1 | 20B29 | 11.2 GB | 7.2 GB | 17.8 GB with the cache | in the files | 5.1 GB | 5.0 GB with the cache |
| 11.7.11 | 20G1443 | 11.5 GB | 7.5 GB | 18.4 GB with the cache | in the files | 5.4 GB | 5.2 GB with the cache |
| 12.0.1 | 21A559 | 11.3 GB | 7.0 GB | 18.0 GB with the cache | in the files | 5.9 GB | 5.3 GB with the cache |
| 12.7.6 | 21H1320 | 11.5 GB | 7.0 GB | 17.7 GB with the cache | in the files | 5.9 GB | 5.5 GB with the cache |
| 13.0 | 22A380 | 11.3 GB | 6.7 GB | 13.0 GB | 3.6 GB | 5.0 GB | 1.4 GB |
| 13.7.8 | 22H730 | 12.2 GB | 7.1 GB | 13.7 GB | not measured | 5.2 GB | 1.5 GB |
| 14.0 | 23A344 | 12.8 GB | 7.5 GB | 14.6 GB | not measured | 4.9 GB | 1.6 GB |
| 14.8.10 | 23J643 | 13.6 GB | 7.8 GB | 15.1 GB | 4.5 GB | 5.2 GB | 1.6 GB |
| 15.0 | 24A335 | 14.5 GB | 8.3 GB | 15.9 GB | not measured | 5.4 GB | 1.9 GB |
| 15.8.5 | 24H350 | 15.6 GB | 8.7 GB | 16.9 GB | 5.3 GB | 5.8 GB | 2.1 GB |
| 26.0 | 25A354 | 16.9 GB | 9.3 GB | 18.2 GB | 5.8 GB | 5.9 GB | 2.2 GB |
| 26.7.5 | 25G450 | 18.4 GB | 9.8 GB | 19.3 GB | 6.2 GB | 6.1 GB | 2.4 GB |

All sizes **[L]**. "Command line tools" are `/bin`, `/sbin`, `/usr/bin`, `/usr/sbin`, `/usr/lib`, `/usr/libexec`, the drivers and a few folders that they read; the exact list is the
one `from: host` has as `small`. Its download is nearly as large as the whole, since the archives aren't sorted by folder: it saves disk, not network.

- **Time, once per version and Mac:** GitHub's Linux machines read and unpacked all files in one to three minutes with four processors **[L]**. On a Mac, writing them comes on top: some five minutes **[E]**. At
  home the network decides: 9 GB take 12 minutes at 100 Mbit/s.
- **Each start:** a list of what process 1 reads ahead has to be made once per version (`vmm/ci/warmlist.sh`, one start), or a start takes longer **[M]**.
- **10.x:** the last installers have 4.72 GB (10.13.6), 5.54 (10.14.6), 7.74 (10.15.7), 5.01 (10.12.6), 6.20 (10.11.6), 5.72 (10.10.5), 4.45 (10.8.5) and 4.72 GB (10.7.5) **[L]**.

## How it would work

1. **Find the parts.** `AssetData/payloadv2/payload.NNN` are 36 to 51 archives of macOS's files (Apple's own format, packed in pieces with xz). `uvm` reads zips on Apple's server in ranges
   already. Archives that hold only the library caches for Apple silicon, Rosetta and Macs before 2013 are skipped.
2. **The library cache** is in the archives in 11 and 12. From 13 on it is an image beside them, `image_patches/cryptex-system-x86_64`, as a patch to nothing in Apple's form "RIDIFF10".
   Its last part holds the contents of the image's files, one after another, and the cache's files lie whole in it: their own headers say where each ends. In 15.8.5 they are 7 files of 4.98 GB,
   as on a Mac with 15; in 13.0 5 files of 3.46 GB, in 14.8.10 6 of 4.24 GB, in 26.7.5 7 of 5.79 GB (`compat/ci/cache-walk.py` **[L]**). So `uvm` needs no private function of Apple's for them. The other 50 to 220 MB of the image are WebKit and the like **[E]**;
   their names stand in the patch's first part, whose form isn't worked out. Apple's `RawImagePatch` (private, in `libParallelCompression` from 13 on) makes the whole image from it **[E]**.
3. **Check it.** Every update has a list of all files with their hashes (`*.mtree`, 51 to 65 MB) and Apple's signature on it for Intel Macs (`*.mtree.x86legacyap.im4m`) **[L]**. So each file can be
   checked against Apple's signature, not only against a hash of ours. Until that is written, `uvm` would carry a SHA-256 for each part that it reads, as for the recovery systems.
4. **Make the disk.** `hostfs copy` and `base-spec.sh` make a base out of all of a macOS's files on an HFS+ volume today, for `from: host`. They would get the unpacked folder in place of `/`. The seal of
   Apple's system volume doesn't matter there, which is why macOS 11 and later can be put together from files at all.
5. **The kernel** is the one of recovery, byte for byte (compared on 24H241 **[M]**), so all that we know about starting each version holds.
6. **10.x** has no such update. There, `compat/ci/installdisk.sh` unpacks Apple's installer packages into a disk without a VM. That worked for 10.7 and 10.8 up to launchd, through firmware; a
   command never ran on such a disk **[M]**.

In a manifest this would be `from: macos:15.0`, with `from: macos:15.0/small` for the command line tools, beside `recovery:` and `host`.

## What isn't known

- Whether the other versions start from all their files as 15 does. They all start from recovery's files, on the same kernel.
- **Services.** With `from: host`, `trustd` ends at once and `codesign -v` gets no answer (host-base.md). A base from Apple's update has the same files, so it has the same gap until that is solved.
- **The user's data folders.** The update holds templates for `/private/var` and the like (`System/Library/Templates/Data`, 0.8 to 1.0 GB). A running Mac has them filled in; here `base-spec.sh` has to.
- **Room on GitHub's Macs** for a base of this size beside the archives. The trial shows it.

## Suggested trial

One Mac job with 15.8.5: read the parts, unpack, make the base, start it five times beside recovery's 15.8.5, run `zsh`, `git --version`, `codesign -v` and a small SwiftUI program. The reader and
the unpacker are mostly there, in `compat/ci/full-facts.py`. If it starts, step 2 is the same work for each version plus the table of hashes, which Linux machines make in three minutes per version.

## Only the library cache

`compat/ci/library-cache.py VERSION|BUILD|ADDRESS arm64e|x86_64h DIR` takes only macOS's library cache out of an update, on Linux or a Mac, and reads just the ranges it needs. Every page is checked
against the cache's own signature, and that signature's hash against the update's trust cache. For Intel that list has Apple's signature. For Apple silicon Apple signs it for each Mac on its own,
so there the check only says that the parts belong to this update. Measured on GitHub's Linux machines **[L]**:

| macOS | arm64e: download, on disk, time | x86_64h: the same |
|---|---|---|
| 11.0.1 | 0.52 GB, 2.24 GB, 10 s | 0.65 GB, 2.44 GB, 11 s |
| 12.7.6 | 0.68 GB, 2.95 GB, 11 s | 0.83 GB, 3.19 GB, 12 s |
| 13.0 | 1.82 GB, 3.28 GB, 26 s | 0.96 GB, 3.46 GB, 15 s |
| 14.8.10 | 2.19 GB, 4.09 GB, 28 s | 1.15 GB, 4.24 GB, 15 s |
| 15.8.5 | 2.48 GB, 4.92 GB, 35 s | 1.35 GB, 4.98 GB, 18 s |
| 26.7.5 | 3.19 GB, 5.81 GB, 46 s | 1.60 GB, 5.79 GB, 22 s |
| 27.3.1 | 1.56 GB, 7.23 GB (82 files), 30 s | no Intel Macs from 27 on |

macOS 27 packs the image in pieces of LZRAVEN ("pbzm") in place of xz ("pbzx"). Before 27 not even Apple's own library can unpack that, so `compat/ci/lzraven.c` does. Every page of the 7.23 GB is the one that the cache's signature names ([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51808378414)).

## Sources that helped

| Source | Licence | Used for |
|---|---|---|
| [liblzraven](https://github.com/anat0m1a/liblzraven) by anat0m1a, commit 700b88c | 0BSD | LZRAVEN's format, tables and order of reads: read, then written anew as `lzraven.c` |
| [The Apple Wiki, OTA updates](https://theapplewiki.com/wiki/OTA_Updates/Mac) | a wiki, read only | The addresses of Apple's updates for each version; the files come from Apple |
| [ipsw](https://github.com/blacktop/ipsw) by blacktop, its issue on macOS 27's updates | MIT, read only | That "pbzm" is LZRAVEN |
