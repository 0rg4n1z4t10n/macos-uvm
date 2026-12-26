# Open questions

What nobody has explained, checked or measured, as of 26 December 2026, 05:00 UTC.

## Unexplained

| Question | What is known |
|---|---|
| Why do GitHub's Macs fall silent when VMs start? | About one in 13 starts; a 300-line program does it. Inside Apple's or Anka's software |
| Six page-fault crashes of the kernel at the start | Rare, on GitHub's Macs. The crash we found in Apple's source fits none of them |
| Starts that print nothing | Two or three seen in all. The tool starts once more after 30 s |
| Why did 1,024 disk buffers slow process 1 down? | 3.5 s against 2.1; 2,048 is fine |
| One start of 6.43 s with 2 MB pages | First blamed on a busy disk, then on memory. Not repeated |
| Why is `launchd` slow with macOS's full library cache? | 8.7 s, once 27.8, against 1.5 to 1.8 |
| Process 1's half second when the kernel is kept ready | 0.15 s of it is the VMM's; the rest may be chance |
| Why did a new mapping for the framebuffer not work? | Apple's hypervisor says it's fine, the VM stops all the same. Worked around |
| Two counts of release 0.0.6's checks | 25 passed by the reports, 23 by counting the lines |

## Not measured

- **An Intel Mac that isn't a VM itself.** All Intel figures are from GitHub's Macs. The estimate for a real one is under 1 s.
- **Each change's share of today's start**, in one session, with the tool made for it (`vmm/bench`). Promised for the end.
- **The simulated iPhone on a real Mac**, where most of its 7 to 21 minutes should vanish.
- **Apple silicon with `uvm` itself**: images, runners and layers there, not only the test app.
- **Start on a slow Mac under 1 s**, the owner's third target. 2 MB pages bring 0.9 to 1.8 s, but aren't safe for every Mac.

## Not finished

- Safari's pages, the shapes of menus, the clipboard and the full screen: in boot test 0.0.24, not yet seen on the owner's Mac.
- The guest's own menu bar: its program runs, and the window server never shows its window.
- An app started from another one, like Web Browser from Terminal, has no Dock icon of its own.
- UI tests of iOS apps: one step from the end.
- Shared folders, `--secure`, older versions by name, services with the Mac's own files: written and tested in parts, not released.
- Swift programs built on Linux: `uvm` starts on a Mac, no VM has run with them. Until then releases are built on one ([chapter 6](chapters/06-images-and-registry.md#the-package-built-on-linux)).
- 10.4 to 10.6, and the first builds of 10.8 to 10.15: need discs or installers that somebody still has.
- A 2nd, separately installed Intel Mac to compare the hash of the system files with.
- The four edk2 changes: ready; sending them is the owner's step.

## Where our own records disagree

| Topic | One source | The other |
|---|---|---|
| Our kernel against Apple's through firmware | "a little faster" | 43.1, 40.7, 41.9 s against 43.6, 43.6, 60.7: overlapping but for one start |
| Unpacked library cache | 1.3 s (READMEs) | 1.1 to 1.2 s (`122.log`, `119.log`) |
| Disks on virtio | about 0.9 s (README) | within the spread (`052.log`) |
| Keeping the kernel ready | 0.5 s, faster in 5 of 5 (`523.log`) | faster in 3 of 5 (`522.log`), Macs lost |
| Waiting processors use pages ahead | 3 of 3 faster (`500.log`) | 4 of 5 slower (`533.log`) |
| Clean starts with the signature in two parts | 9 and 10 of 10 in early reports | 20 of 20 in the logs at the end |
| Six small kernel cuts | 0.5 s on ordinary Macs | nothing on a quick one |
