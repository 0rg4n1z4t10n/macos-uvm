# A remote session into the test VM

2026-12-25, 21:12 to 21:33 UTC, boot test 0.0.14 on the owner's M5 Max.

- **Why:** each question took a build, a hand-over and a run by the owner, or a wait for a GitHub Mac. The owner proposed a tunnel with SSH into the VM.
- **How:** a button in the test app, off until pressed. The owner's own tunnel ends at a port on the Mac's loopback address, from which each connection goes over
  vsock to a small SSH server of ours in the VM. It takes one key, no password and no forwarding. The VM has no network, and no way leads to the
  Mac's files or shell. It closes when the owner presses Stop, when the VM stops, or after two hours.
- **Worked at the first try.** First command after about 3 s.

| Question | How | Answer |
|---|---|---|
| Does each new window server wait 30 s? | Ended it and let launchd start it again, then read the time of the last picture from the graphics driver's entry in `ioreg` | Yes, 30.x s, 3 of 3 |
| Who switches pictures on? | A small disassembler of ours, run in the guest, listing who calls what | A timer at 30.0 s; `SLSInitialEnableOfDisplayUpdates` is the way in for others |
| Does calling it help? | A small program that calls one named function | First picture after 1.2 s, 2 of 2 |
| Disk Utility | Started it, took the guest's own picture | Draws right. Lists the disks once `diskarbitrationd` and `storagekitd` run |
| Startup Disk, RepairAssistant | Same | Draw right. Startup Disk's list is empty |
| Startup Security Utility | Looked at its folder | No program in this image, only texts and pictures |
| Language Chooser | Same | Runs, no window after 14 s, cause open |
| The Dock click's error -600 | Started `appleeventsd` by hand, then Terminal | Answered |
| An app's menus through accessibility | A small program that lists them | Refused (-25211): it needs an entitlement that must be built in |

- **Traps:** the guest can photograph its display before the window server shows anything, so its own picture can't time the 30 s. Programs end when the
  connection that started them closes. Whatever has to be there before the first process, such as the key store, can't be tried in a running VM.
