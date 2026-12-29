# Three seconds of grey

29 December 2026, 09:30 to 11:30 UTC. Pedro wants Terminal's window from each old recovery, and soon. The shell in 10.9.5 answered after 2.5 s. The window came at 5.4.

**Wrong first.** One file in the window server's folder says that this start isn't the first, and without it the server does more. It sounded right. We made the file, and the window came at 5.4 s.

**Somebody has to say go.** The window server starts blind: it takes windows, draws them and shows nothing until the login tells it that all is ready, or 3 s have passed. In a recovery whose only program is Terminal nobody ever says so. One call with no arguments, there since 10.7: now the first picture is there after 3 s.

**Fonts, each time.** In 10.15.7 a font service worked for 1.4 s of each start. On a Mac it keeps its list of fonts on the disk. In a recovery it doesn't, as nothing there lasts, and each release finds out in its own way: one tries whether the disk can be written, another looks for a folder. But all of them look first for a list that came with the system, and recoveries come without one. So Apple's service now makes it once, while we make the base.

**43 libraries with one name.** 10.12.6 was the last without a library cache. The tool that makes it said that it couldn't find Security, which was there. In its public source a library isn't known by its name but by the id that the linker gave it. Our stand-ins for missing libraries are copies of one file. For the tool they were one library, and everything that needed the other 42 went out, Security first.

**What we learned.** Both long waits were in no profile: a processor that does nothing leaves no samples. The first was found by asking what the picture waited for, not what the processors did.
