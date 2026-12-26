# All of macOS as a base, for any version

Written 2026-12-25 as a proposal, brought up to date 2026-12-26: **it is written and checked on Linux, and has not started on a Mac yet.** Until now a base was Apple's recovery system of a version (`from: recovery:15.0`), or all files
of the macOS that the Mac itself runs (`from: host`, see `docs/host-base.md` on `claude/host-base-i8co8m`). This is the case between them: **all of macOS, in a version that the Mac doesn't run.**

Marks: **[L]** read from Apple's files on GitHub's Linux machines today (`compat/ci/full-facts.py`, `compat/ci/cryptex-facts.py`, `compat/ci/cache-walk.py`, [run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51804485973)),
**[M]** measured on a Mac, **[E]** expected.

## In short

- **11 to 26: every version, straight from Apple.** The whole update that we take the recovery system from also holds all of macOS as plain files in archives, and we read only the parts for
  Intel. No installer has to run, and no VM either.
- **Cost:** 6.7 to 9.8 GB to download in place of 0.6 to 1.5, and 17 to 26 GB on disk, once per version and Mac. The start stays about the same **[E]**: with all of a
  macOS 15's files it took 1.9 to 2.4 s to the first command, against 1.8 to 2.0 s with recovery on the same Macs **[M]** (host-base.md).
- **10.10 to 10.15, 10.8 and 10.7: the last build of each**, from Apple's installers, 4.5 to 7.7 GB. **10.9: only with an installer that the user has.**
- **Smaller form:** the command line tools with all libraries, 4.9 to 6.1 GB to download and 5 to 9 GB on disk.
- **Where it stands:** `from: macos:15.8.5` is in `compat/whole/patch`, on top of uvm 0.0.10. Linux machines unpack 11 to 26, make the boot disk and compare each file on it. What is left is the start on a Mac. 10.x only if somebody needs it.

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

## How it works

1. **Find the parts.** `AssetData/payloadv2/payload.NNN` are 36 to 51 archives of macOS's files (Apple's own format, packed in pieces with xz). `uvm` reads zips on Apple's server in ranges
   already. Archives that hold only the library caches for Apple silicon, Rosetta and Macs before 2013 are skipped.
2. **The library cache** is in the archives in 11 and 12. From 13 on it is an image beside them, `image_patches/cryptex-system-x86_64`, as a patch to nothing in Apple's form "RIDIFF10".
   Its last part holds the contents of the image's files, one after another, and the cache's files lie whole in it: their own headers say where each ends. In 15.8.5 they are 7 files of 4.98 GB,
   as on a Mac with 15; in 13.0 5 files of 3.46 GB, in 14.8.10 6 of 4.24 GB, in 26.7.5 7 of 5.79 GB (`compat/ci/cache-walk.py` **[L]**). So `uvm` needs no private function of Apple's for them. The other 50 to 220 MB of the image are WebKit and the like **[E]**;
   their names stand in the patch's first part, whose form isn't worked out. Apple's `RawImagePatch` (private, in `libParallelCompression` from 13 on) makes the whole image from it **[E]**.
3. **Check it.** `uvm` makes one SHA-256 of everything (names, modes, owners, flags, contents) and compares it with the one in its list. Linux machines made that list, and there each file was checked against Apple's signature
   (`whole-macos.py VERSION DIR --signed`): every update has a list of all files (`*.mtree`) with Apple's signature on it for Intel Macs (`*.mtree.x86legacyap.im4m`). In it, `mtree.txt` has the names, and `digest.db`, in a form that
   Apple hasn't described, a SHA-256 of each 16 KB of each file, filled up to a whole block. In 11.0.1 to 26.7.5 they fit for all files but the very small packed ones, which macOS keeps beside their names and not in blocks of their
   own; those only have the SHA-256 of Apple's update as we got it over https **[L]**. The library cache is checked page by page against its own signature, and that one against the trust cache that Apple signed.
4. **Make the disk.** `hostfs copy` and `base-spec.sh` make a base out of all of a macOS's files on an HFS+ volume today, for `from: host`. They get the unpacked folder in place of `/`, and a list with each file's real mode, owner and flags, since nothing is unpacked as root. The seal of
   Apple's system volume doesn't matter there, which is why macOS 11 and later can be put together from files at all.
5. **The kernel** is the one of recovery, byte for byte (compared on 24H241 **[M]**), so all that we know about starting each version holds.
6. **10.x** has no such update. There, `compat/ci/installdisk.sh` unpacks Apple's installer packages into a disk without a VM. That worked for 10.7 and 10.8 up to launchd, through firmware; a
   command never ran on such a disk **[M]**.

In a manifest this is `from: macos:15.0`, with `from: macos:15.0/small` for the command line tools, beside `recovery:` and `host`. A build (`macos:24A335`) and the newest of a release (`macos:15`) work too.

**What happens on the Mac.** The first build that names a version fetches and unpacks it once, into uvm's cache, without root. The VM then reads the files from that folder while it runs: the disk is a map of a few hundred MB, as with `from: host`.
An image holds the version, the build and two hashes, and none of Apple's files. Another Mac that pulls it does the same and refuses to go on if its files or its kernel differ.

## What isn't known

- Whether the other versions start from all their files as 15 does. They all start from recovery's files, on the same kernel.
- **Services.** With `from: host`, `trustd` ends at once and `codesign -v` gets no answer (host-base.md). A base from Apple's update has the same files, so it has the same gap until that is solved.
- **The user's data folders.** The update holds templates for `/private/var` and the like (`System/Library/Templates/Data`, 0.8 to 1.0 GB). A running Mac has them filled in; here `base-spec.sh` has to.
- **Room on GitHub's Macs** for a base of this size beside the archives. The trial shows it.

## The trial on a Mac

`compat/whole/mac-trial.sh`, one job with uvm's PKG: 15.8.5 with all its files beside recovery's 15.8.5, five starts each in turns; then `zsh`, `osascript`, `sqlite3`, `ruby`, `codesign` and a web request in it; then 13.0's command line
tools. It hasn't run yet.

## What Linux checks

`compat/whole/base-check.sh VERSION WORK` unpacks a version, makes the boot disk with the scripts that uvm uses, lets Apple's `fsck_hfs` look at it, mounts it and compares every file, link, mode and owner with what came from Apple.
`compat/whole/swift-check.sh` has uvm's own unpacker do the same version and compares both. `.github/workflows/compat-whole.yml` runs them for the versions in `compat/whole/request.json`.

- **Names:** 18 to 52 files a version have letters outside ASCII in their names. `hostfs` left them out until 26 December, for `from: host` too, and with them Apple's Japanese fonts. It keeps accents, kana and Chinese characters now, in the
  two-part form that HFS+ wants.
- **WebKit's helpers and the like**, the 50 to 220 MB of the image beside the library cache, are missing from 13 on.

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
| [ipsw](https://github.com/blacktop/ipsw) by blacktop | MIT, read only | Its issue on macOS 27's updates: that "pbzm" is LZRAVEN. That Apple's `RawImagePatch` makes the image out of "RIDIFF10" |
| [XNU](https://github.com/apple-oss-distributions/xnu), Apple's public source, 8020.121.3 and 8792.41.9 | APSL 2.0, read only | The numbers of the flags behind `UVM_VMM_FRESH_PANIC` ([version-toggles.md](version-toggles.md)) |
