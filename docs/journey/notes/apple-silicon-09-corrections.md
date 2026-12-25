# Corrections to chapters 11 and 12

Read against our logs on 25 December, 21:46 UTC. Everything not listed here agrees with them.

**Chapter 11**

- "answers to 19 kinds of calls to the monitor": it is one kind of call, for pointer-authentication keys, made from 19 places in the kernel. The public framework refuses it,
  so each place is changed in memory to make a call that we may answer. A second kind, the question for the default keys, stopped a start mode in 0.0.5.
- "the newest level, 0, fails, and 1 and 2 draw": 3 and 4 fail too. On the real Mac level 2 then ended our process (0.0.10), level 1 didn't (0.0.11).
- "A click on the Dock icon failed with error -600": the request failed, but the click worked from 0.0.13 on, because the helper then sent Cmd+N. In an app where Cmd+N does
  something else it would have been wrong.
- The see-through bars, second cause: Terminal's own setting for a dark look and `AppleInterfaceStyle` were tried first and changed nothing.

**Chapter 12**

- "The VM's own picture can't be used to time the black, since it can be taken before the window shows anything": before the *window server* shows anything. The time came from
  the graphics driver's entry for the window server, which says when it last handed over a picture.
- The safety check at the start: it stopped the hand-over to the session that was to build it, before any work, because the owner had only asked whether it would help. The owner's "Yes, build it" came at 19:26:35 UTC.
