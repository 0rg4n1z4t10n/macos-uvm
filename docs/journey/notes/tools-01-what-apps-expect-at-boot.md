# What programs expect from the start of macOS, and our own process 1 didn't do

2026-12-25 and 26, tool sessions 4 and 5.

- **Seen:** npm, Firefox and Playwright's WebKit ended with an abort, Playwright's Chromium with a trap, each within its first second and without a message.
- **How we looked:** a small library of ours loaded into the program (`layers/mac/probe/trace.c` on the branch `claude/project-thread-apw05t`) writes where it stood when it ended itself, and the messages
  that Apple's libraries leave for a crash report. For Chromium only addresses came out; its machine code, read on Linux, gave the rest.
- **Cause 1, a security session:** Apple's launchd gives every program one. Ours have session 0, and Apple's LaunchServices ends any program that registers as an
  app or sets its title in session 0. That was npm's fault from session 2 on; we had worked around it in Node itself.
- **Cause 2, the version number:** `kern.osproductversion` is empty until process 1 sets it, and only process 1 may, once. Chromium reads it first thing and ends
  itself when it is empty.
- **Cause 3, the register of running apps:** Firefox, Chrome and WebKit ask `launchservicesd` for a number and end without one. With it and five more of Apple's
  services Playwright's Chromium and Firefox open a page, click a button and take a picture, and Chrome runs a page's script.
- **Cure:** causes 1 and 2 are two or three system calls in our process 1 and our agent, for every VM. Cause 3 is a layer of services (`apps`) for those who need it.
- **Dead end:** signing Chrome's programs again, so that it accepts our stand-ins for missing frameworks. It works but changes the app. Chrome only refuses files
  without any signature, so the stand-ins get one of the kind that Apple's linker makes.
- **Proven** on a Mac in session 5 (51900139653): the version reads 15.8.3, commands have session 100000, and Node sets its title without our workaround.
- **WebKit:** `sample` shows it idle in its event loop: an app waits for its first event, which `appleeventsd` brings. Recovery has the program and no job for it. Our job for it is written, not tried.
- **Firefox:** the kernel's log says "[firefox: killed] sending signal 9 and force exiting process". XNU's source has that line in one place, the end for a forbidden use of message ports. The likely one is a
  crash reporter's exception port in a hardened program (`kGUARD_EXC_EXCEPTION_BEHAVIOR_ENFORCE`); Playwright's build has no crash reporter. We first took it for another program's doing. The test is written, not run.
- **Open:** Chrome crashes while it closes its window. The machine code there, read on Linux, removes an entry from a list with one entry for each display. The VM has none, which is
  likely the cause. The test, beside Apple's window server, is written, not run.
