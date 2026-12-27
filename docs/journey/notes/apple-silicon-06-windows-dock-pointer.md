# Guest windows that behave like windows of the Mac

2026-12-25, boot tests 0.0.8 to 0.0.14.

- **The way:** the guest has one display that nobody sees. A helper reports each window's place, and the host shows that part of the display in a
  native window of its own. Known limit: where guest windows overlap, one shows in the other.
- **Pointer 10 points too low:** only in windows at the top of the screen, and gone after moving one. Cause: the Mac pushes new windows below its menu bar,
  and we kept counting from where we had asked for them. Cure: count from where the window really is, and tell the guest its real place. The guest's pointer became the
  Mac's own cursor, so only one shows. Right on the Mac since 0.0.12; the arithmetic is tested on Linux.
- **Name in the Dock:** the Dock takes it from the folder of the running program, and setting it later has no effect. Cure: a small app folder named after
  the guest's app, made beside the disks, with a copy of our program (0.0.13). The icon comes from the guest at run time.
- **The red button:** our first version ended the app with its last window. The owner: "we shouldn't change any application behavior". Now the guest's app decides,
  and the Dock icon stays as long as it runs.
- **Click on the Dock icon:** macOS's own request to an app ("reopen") failed in the guest with error -600, so we sent Cmd+N instead. Cause: Apple's event
  service, `appleeventsd`, never started: recovery holds the program but no job for it. Proven live: with it, the request is answered.
