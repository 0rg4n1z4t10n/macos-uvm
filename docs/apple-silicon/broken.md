# Broken on this branch

What a change of ours broke or what we know to be wrong, until it's fixed. Nothing on this list may reach `master` with the change that brings it.

| What | Since | How seen |
|---|---|---|
| 27.3.1 in full: the Apple logo stays 14 to 22 s in about one of four starts | first full start, 28 December 2026 | the card's picture log. The login window waits for the window server |
| 11.7.11's recovery: one kernel panic, "Spinlock timeout", in about ten starts with 4 processors and heavy disk work | 28 December 2026, once | the VM's last words |
| Full macOS from the window: 27.3.1 and 15.6.1 haven't gone from download to desktop with the app's own program yet; the other four have. Keys and clicks from the Mac's window aren't proven; sent inside the VM they arrive | boot test 0.0.51 | the session's try. It can't click in a window of the Mac |
| Recovery's own start page (Recovery Springboard) isn't shown. It opens Recovery Assistant, which stops at "Activate Mac: Failed to create activation request" in 27.3.1 and 11.7.11 | boot test 0.0.48 | the session's pictures and log. Apple's activation check, which we don't touch. A clean way would be a VM that Apple's service knows |
| Full macOS from the window: one app alone, without the desktop. It opens on the full desktop instead | boot test 0.0.49 | not built yet |
| Boot test, session of experiments: a version that a session copied and that you delete afterwards counts for the session from then on | boot test 0.0.48 | by reading: the blocks are the session's alone then |
