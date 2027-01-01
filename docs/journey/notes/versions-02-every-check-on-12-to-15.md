# One word that three layers dropped

27 December 2026. With every security check on, apps opened in macOS 26 and 27 but not in 12 to 15. We looked for the reason in Apple's kernels, on Linux.

- **The kernels part where the behaviour does.** Up to macOS 15, Sandbox asks whether this is a restore system before it goes looking for a protected start disk. macOS 26 doesn't ask any more. Our base lies in memory in this mode, so there is no such disk, and everything
  that isn't on Apple's file system is refused, `/dev` too.
- **We had the fix since 0.0.34 and had switched it off for this case.** The loader writes the word "Restore" where the kernel looks. A condition left it out for a base in memory, and the prepared kernel, which saves us time at each start, never noted where the word goes. Taking
  away the condition alone would have changed nothing.
- **Recovery doesn't say the word itself.** We had written that launchd takes it from the disk later. Recovery's own file has no such entry in 12.6.1, 13.6 and 14.6.1, so here the word is ours for the whole run.
- **13.6 also stops with system protection on, and that is still a guess:** 12 and 13 ask for the same word each time a program starts, 14 no longer does.
- A dead end: we suspected that the library cache lacks its protection mark in older recoveries. An unpacker showed no marks at all, because it doesn't print them. Read from the disk's own records, the mark is there in every version we looked at.

Not tried on a Mac at the time of writing.
