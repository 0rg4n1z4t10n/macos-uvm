# The same graphics programs, compiled twice at every start

27 December 2026, the owner's M5 Max on mains power, load about 3 of 18 processors, boot test 0.0.30's session. The power mode can't be read from the sandbox. macOS 26.7.2 on the Mac, 27.3.1's recovery in the VM.

Terminal stood still for a whole second in the middle of its start. We looked at where its main thread was, every 24 ms: it waited for an answer about **its own icon**. A window that may have tabs has a picture of the app for the
tab bar, also when no tab bar shows.

**Why an icon takes a second.** We took the same looks at all programs of the VM. The icon service draws with the graphics card, and Apple's compiler ran for it, for the window server and for Terminal, three of them
at once. A Mac compiles such programs once and keeps them. Our VM starts with empty folders every time.

So we kept those files from one VM and gave them to the next. That was worth half a second, and showed the next wait: the VM's window server stood still for 0.35 s, twice, waiting for the screen to take
its picture. This time the reason was **on the Mac's side**. Apple's framework turns the guest's graphics programs into ones for the real card, and those were compiled anew at each start too. Metal has a call that says where
to keep them.

| Middle of five starts, ms, in turns | As it was | The Mac's kept | The VM's kept | Both |
|---|---|---|---|---|
| launchd and the window server | 1242 | 1226 | 1414 | 1058 |
| Terminal, up to its first window | 2018 | 1234 | 1114 | 783 |
| From the click to the picture | 3966 | 3247 | 3603 | **2630** |

A second round, 12 starts, gave 4181 and 2658.

**With the noise gone, small things could be seen.** launchd's small tasks took 0.15 s each. By hand, later, the same programs were done in 0.003 s, so we took the rest for waiting for the disk. Three processors had nothing
to do meanwhile, so now they read what the last start had read, 400 MB in 0.14 s. That took Terminal from 2530 to 2245 ms.

**The gain was real, the reason was half wrong.** With everything in memory those tasks still took 0.15 s each. By hand they had ended at once because macOS lets only launchd start them. The looks at them show what they do: read
the description of each class in macOS's libraries, one after the other. A full macOS has a mark in its library cache that says "nothing is missing here, skip that". Recovery lacks some libraries, so the mark isn't there, and
every program with a window pays for it. That is the next thing to look at. ([It led further than that.](apple-silicon-26-two-calls-for-each-pointer.md))

**Dead ends:**

- Keeping the drawn icons and the list of apps brought nothing on top.
- Asking for the icon early, from a small program of ours, brought nothing either: that early the icon service answers with a placeholder.
- Two more of launchd's tasks taken out brought 0.01 s: the next program then does the first reading. And `seputil` may not be replaced at all, the VM ends without it.
- Files put in the wrong way looked like a cure that doesn't work: `tar` refuses to write through the link `/private/var/folders` unless told to (`-P`).

**What it costs:** the card now runs in our own process again, because only there can we say where Metal keeps its files. At that level windows aren't see-through any more. A window over colored stripes, seven materials and a
menu looked right, only opaque.

In a web page text, gradients, shadows and drawings were right, but a blurred pane wasn't blurred, and a WebGL drawing stayed empty.

**Not proven yet:** the gain in the app itself, outside the sandbox. A way to have the kept programs and the blur. Anything on another Mac.
