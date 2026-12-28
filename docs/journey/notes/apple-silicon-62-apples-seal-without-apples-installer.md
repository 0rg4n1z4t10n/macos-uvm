# Apple's seal without Apple's installer

28 December 2026. macOS's system volume carries a seal: a tree of checksums over every file, whose topmost hash Apple signs. An installer makes the seal on each Mac, from a volume without one and a list. If we want to build a disk of the whole macOS ourselves, the seal is the first question, and it has a clear answer: the hash is Apple's, or it isn't.

**It is.** For 27.3.1 our recovery VM, with the tools on Apple's own restore disk, seals the system volume in 46.5 s, and the tool finds the hash that Apple signed. With one byte added to one file it refuses.

**The way there.** Apple's encrypted system part (11.3 GB) opens in 5 s, to a plain disk of 14.4 GB with one unsealed volume. So nothing is copied file by file, as an installer would. `mtree` then gives every file the times and owners of Apple's list, and `apfs_sealvolume` does the rest.

**Dead ends.**
- `asr`, Apple's tool for copying volumes: not needed.
- `mtree` without the list of renamed folders finds 334,097 differences. The second list has to be named with its whole path.
- `apfs_sealvolume` takes the signed hash as Apple packs it, not unpacked, and only with a certain set of its options.
- Mounting the volume to write on it afterwards marks the seal as broken, for good. So all changes come before the seal.
- `diskutil` gives a system volume a partner for data only when both belong to a group, and no tool on the restore disk gives a finished volume a group. A small tool of ours writes that one field. The seal doesn't cover it.
