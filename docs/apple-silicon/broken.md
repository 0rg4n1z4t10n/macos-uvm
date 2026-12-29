# Broken on this branch

What a change of ours broke or what we know to be wrong, until it's fixed. Nothing on this list may reach `master` with the change that brings it.

| What | Since | How seen |
|---|---|---|
| 27.3.1 in full: the Apple logo stays 14 to 22 s in about one of four starts | first full start, 28 December 2026 | the card's picture log. The login window waits for the window server |
| Full macOS from the window: 15.6.1 hasn't gone from download to desktop with the app's own program yet, and 27.3.1 only from the finished system disk on (agent, test user, desktop, five single apps); the other four have. Keys and clicks from the Mac's window aren't proven; sent inside the VM they arrive | boot test 0.0.51 | the session's tries. It can't click in a window of the Mac |
| Boot test: the graphics card's cures for lent memory (0.0.57, 0.0.58) are tried with 27.3.1 and 11.7.11 only, and a lent buffer of about 512 MB that moves would end the VM (fixed in the Apple silicon branch, not merged yet) | boot test 0.0.57 | by reading |
| Boot test, session of experiments: a version that a session copied and that you delete afterwards counts for the session from then on | boot test 0.0.48 | by reading: the blocks are the session's alone then |
| 11.7.11's recovery: kernel panic "Spinlock timeout after 12584066 ticks" (0.52 s) with 4 processors and heavy disk work, 3 of about 12 runs. A processor that holds a lock stands still for longer than half a second: most likely it waits inside our program for the Mac's disk. The boot argument `slto_us` didn't move the limit | 28 December 2026 | the VM's last words. With 1 processor no lock is waited for |
| 11.7.11 in full: the sealed system volume's total isn't Apple's, though all that Apple's four lists say of it fits. **Cause unknown.** It's sealed with its own total, and the kernel checks it against that | 28 December 2026 | Apple's sealing tool ends with status 65 and prints another root hash. The same way of sealing gives Apple's total for 11.3 |
| 11.7.11 in full: the login window's background is black, and its three small icons (Shut Down, Restart, Sleep) have letters of other texts in them. The desktop after it is right | 29 December 2026 | picture of the login window. Drawing there goes through our own way for macOS 11 |
| 11.7.11 in full: `sysadminctl -addUser` hangs at "Creating user record". `dscl` makes the same user, with a password | 29 December 2026 | 90 s without an answer |
| 11.7.11 in full: nothing can be written to the settings (`nvram NAME=VALUE` says "invalid argument"), as there's no settings store | 29 December 2026 | seen once by hand |
| Large output through `uvm-ask guest` gets lost: 200 MB came as 4 to 27 | 28 December 2026 | length compared at both ends; pieces of 4 MB needed 34 more tries for 48 |
| Recovery as a whole, from its own first program: ends at Apple's page "Activate Mac" (27.3.1 and 11.7.11), because the VM has nothing to make the request from. Not worked round. Its apps start one by one | 28 December 2026 | picture of 27.3.1, log of 11.7.11 |
| 27.3.1 in full: three of macOS' own helpers crash in the VM: `DumpPanic` every two minutes, `IOMFB_bics_daemon` and `mobileactivationd` at the start and now and then. Nothing seen that follows from it | first app tests, 28 December 2026 | crash reports. The second reads a value of the screen that our VM doesn't give (no data behind `CFDataGetLength`); the others stop themselves, reason not looked at |
