# One window for nineteen versions (28 December)

Pedro asked for a window that starts any supported macOS, in Recovery or Full, or one of its apps alone, and that keeps working while an experiments session is open.

- **The lists of apps are read, not known.** A version that is on the Mac lists its own files. One that isn't yet lists what the catalogue found in Apple's image (docs/apps). For the versions that the catalogue lacks, only the three
  apps show that were seen to open.
- **Recovery's own screens had been left out of our disk** since programs tell by that folder that they run in recovery. They come back on a second disk at `/Volumes/recovery-screens`. Whether they work from there isn't known yet.
- **What stood in the way of two VMs at once** wasn't the hypervisor but names: one temporary folder for all, `rm -r` of it at the end of each start, a base disk written in place. Now each program has places of its own, a new disk
  replaces the old one only when it's whole, and two locks per version say who uses it and who makes it.
- **A session's limit counts blocks, not files.** The user's downloads lie outside its folder and never counted. But a session's copy of one of the user's disks shares its blocks on APFS and did count. Now those blocks are taken off.
- **A nearly full disk used to end the session.** With the user's downloads beside it, that would punish the wrong one. The session now gets ten minutes to delete, and only what makes its folder grow ends at once.
- **Sizes come from Apple's own lists**: `rig/sizes.py` reads the table at the end of each restore image, a few MB of 13 GB.
