# The 30 seconds before the first picture

2026-12-25, boot tests 0.0.11 to 0.0.14, solved in the remote session.

**Seen:** Terminal's window opened after 2.7 s and stayed black until 31.3 to 31.5 s, in every start. Terminal was already drawn inside the guest and took keys.

| Guess | How it was ruled out |
|---|---|
| It needs a click or a key | Same time without any (0.0.11) |
| The window server waits 30 s for a Metal device. Its code has such a wait | It didn't stand in that wait, and the graphics card was there |
| The card is ready too late | A window server started 5 s later was 5 s later with its picture too: 36.7 s (0.0.12). So the 30 s count from its own start |
| It waits for "VnodeRebirth", a name in its code | Its threads never stood there |
| It thinks that this isn't a recovery system and puts its first display set-up off | A test in the guest says that it counts as recovery |
| It waits for word that its first picture was shown, and drops it after 30.0 s. The code has just that | Emptying that list isn't possible from outside (error 1002); live, it wasn't the cause |
| A setting `IgnoreDisplayReadiness` | No effect |

**Cause:** the window server holds back all pictures until somebody tells it to begin. On a normal Mac that is `loginwindow`, which our
base leaves out. A safety timer, `startupEnableUpdateTimeout`, does it after 30.0 s.

**Cure:** our helper in the guest calls `SLSInitialEnableOfDisplayUpdates()` as soon as the window server answers. No entitlement and no change to any file.

**Proof:** in the running VM, with a new window server each time: first picture 30.x s after its start without the call (3 of 3), 1.2 s with it (2 of
2). Built into 0.0.15, not yet run there.

**Lesson:** we read the code from the symptom's side ("what waits 30 s?") and found several such waits, all innocent. The answer came from listing
everything that calls the function which switches pictures on. In the live VM each guess took a minute instead of a build and a test run.
