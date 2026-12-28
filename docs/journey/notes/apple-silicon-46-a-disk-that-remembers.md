# A disk that remembers

27 December 2026, on the owner's M5 Max, in the last ten minutes of a session.

Every VM so far began with the same disk and forgot what it had written. That's right for a test, and wrong for a machine that you come back to.

Intel had the answer already: what the VM writes goes to a second file, piece by piece, and the disk itself is never touched. The same code now runs behind the Apple silicon disk. Two things were missing:

- **Room.** Our system disk is written by a program of ours, which leaves no free block. It now can leave some, as a hole in the file that takes no space. Apple's own disk check finds nothing wrong with it.
- **Two trees.** At the first write macOS would have made its catalog longer and an attribute tree of its own, up to 500 MB of zeros. Both are there from the start now.

The trial: eight copies of a program and a note in the first start. In the second they were there with the right checksum. Then one more file, `sync`, one file without `sync`, and the VM killed. In the third start everything but the last file was there. The first command came after 104 ms, as with a disk that forgets.

Then the Mac had to be shut down. Not solved: the first stop took ten seconds and had to be forced.
