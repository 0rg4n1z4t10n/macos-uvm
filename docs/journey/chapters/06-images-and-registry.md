# 6. Images, the registry and the command line

## The first design, for Apple silicon

The project began as a tool around Apple's Virtualization.framework, with images as whole disks. The first package, 0.0.1, was out on 23 December at 02:57, two hours after the repository began, and 0.0.2 to 0.0.4 followed the same day. Its images were full macOS disks, cut into pieces of 256 MB for a registry. It was tested as far as GitHub's Macs allow, which can't start such VMs. The Apple silicon side of these images still waits for a real Mac that builds one.

The owner's answer to that size came the same day: no "stock bloated images", and a VM start and an image build within a few seconds once the base is there.

## The second design: recipes and layers

- **`from: recovery`**: the image names Apple's recovery by build and SHA-256 and carries only its own layers. Each Mac makes the base itself.
- **`uvm push`** lists every file it is going to upload and refuses files of the base. A dry run shows the list alone. Before the first push to a public registry, that list was read by hand.
- The format stays the open container standard (OCI), so any registry works.

**First full round trip**, 25 December 02:32 (run 51699883635): build 179 s, push 8 s, pull and base 96 s, first command after 2.7 to 4.1 s. A rebuild with nothing changed took 15 and 29 s.

## The releases

| Release | When (UTC) | What it brought | Checked with |
|---|---|---|---|
| 0.0.1 to 0.0.4 | 23 Dec | The tool, the package, the first VMM | Tests, no VM of the product itself |
| 0.0.5 | 25 Dec 03:08 | The fast start on Intel: first command after 2.7 to 4.1 s | Full round trip on a Mac |
| 0.0.6 | 25 Dec 16:57 | The short driver list, macOS 26 as host, a guest can't end its own VM, first command 2.4 s (macOS 15) and 4.5 s (macOS 26) | The same on both. Two counts of its checks exist, 25 passed or 23, with 2 that may fail in both |
| 0.0.7 | 25 Dec 18:39 | Commands like docker's, published ports, `start` and `restart`, Apache-2.0 | The same, at the third try |
| 0.0.8 | 25 Dec 19:55 | `from: host`, disks without `hdiutil` | 48 of 48 checks on both macOS versions (51832348407) |
| 0.0.9 | 26 Dec 02:35 | Runner images, a network without root, a writable layer for each VM | The same, and one real job through `uvm-runner`. A first run stopped at a check that looked for an old error text |
| 0.0.10 | 26 Dec 03:58 | The runner examples build from the PKG alone, a runner image with Node | The round trip on macOS 15; it also passed on macOS 26 |
| 0.0.11 | 26 Dec 05:42 | `from: recovery:VERSION` for macOS 11 to 26 on Intel, read out of Apple's own updates; `uvm recovery add` for versions that Apple no longer offers | The round trip on macOS 15 |

Fourteen hours lie between 0.0.5 and 0.0.6. The package was ready at noon; it waited for the owner's yes, and at 14:58 the owner said that releases need no asking.

## Things that broke on the way to a release

- **The very first run waited 24 s** for a template of the writable disk. It is made during the build or pull now.
- **macOS 26 looked like a regression:** no VM started there. An old copy of one script (`netkey.py`) was in use; with the current one it worked (99bcec19).
- **A program inside the guest could end its own VM** with one instruction. It gets a fault now (d67693de).
- **A test failed for its own fault:** the program that was to hold a port died, so the check "port is taken" had nothing to find (ed3a3323).
- **Making a disk stopped with a mount that macOS said had worked.** Checked twice now, with a clear message.

- **0.0.7 took three Mac runs.** A second VM was refused before the port check could see its port taken, as uvm starts one VM at a time on Intel. Then the program that was to hold the port died on "Address already in use".
- **A release stopped before any VM:** two licence texts were missing from the package, because the firmware's cache key left out a file. A Linux job checks all of them now.
- **The macOS 26 check fell silent twice**, in 0.0.9 and 0.0.10, always in the part that tried what Linux had built, after the round trip had passed. The Macs were probably lost; no log says so. It blocked no release.

## The package built on Linux

A release asks for three Macs, one of them only to compile. To save it, uvm's Swift programs are compiled on Linux with a small Foundation of our own, since Apple's SDK may not be used there.

- **0.0.8:** ended at once on the Mac, with a class that existed twice. The linker had dropped parts that Swift finds by name; with another linker they stayed.
- **0.0.10:** `uvm` starts on a Mac, with the right version and help. Then the check ended on reading a property list.
- **Why, found in the source and then seen on Linux with the same "Illegal instruction":** property lists with a date ask for the ISO 8601 calendar. In the version of Swift's Foundation that we use (6.0.3) that calendar needs a part which we leave out, and its absence ends the program. The Linux check had passed because it ran against a newer Foundation, where the calendar is built in.
- **Fixed on 26 December**, with the exact version now checked on Linux: 109 of 109 lines like a newer Foundation's. 0.0.11 brought new code that unpacks Apple's updates, and the Linux build stopped at it for want of Apple's Compression library; that part is written too. A Mac hasn't tried either yet.

Releases are still built on a Mac, until the Linux build passes the same checks.

## Shared folders and ports

- **Ports** go over the control channel, so a VM needs neither a network card nor administrator rights for them: 69 to 75 MB/s on GitHub's Macs with four transfers at once, a round trip in 2.9 to 4.3 ms (`022.log`, `024.log`).
- **Folders** (`-v`) use virtio-fs. The Mac's changes are seen by the next command. The first use took 1.5 to 5 s, then 0.05 to 0.06 after our own program did the mounting. Small files are slow, 7 to 22 ms for each new one and over 100 ms when `cp` copies it: macOS asks some 65 questions for that. What macOS remembers was the hard part: it never asks twice for a name, so the VMM listens to the Mac's file events and tells it that the file is gone. Released with 0.0.13 on 28 December.
- **Found on the way:** a VM that was killed while it wrote to a writable *system* disk came back damaged, though everything it had synced was there; its data disk stayed clean, 8 of 8 kills. That system disk now gets a journal at its first write. On 26 December all 96 starts after a kill answered (51904901874). It cost six of GitHub's Macs, which fell silent after 16 to 19 starts each. 0.0.13 keeps what a VM writes over stop and start, and refuses a start after a kill.

## The licence

The repository was opened without one. On 25 December the owner put all their projects under Apache-2.0, with other licences only on the files that need them. An audit followed: every file that isn't Apache-2.0 is named with its source, a check keeps that list right, and a configuration without any licence was replaced by our own. What helped us is in [credits.md](../../credits.md); code under the GPL was read, not copied.

Sources: [docs/releases](https://github.com/0rg4n1z4t10n/macos-uvm/tree/master/docs/releases), [runs.md](../runs.md), the tool stream's notes.
