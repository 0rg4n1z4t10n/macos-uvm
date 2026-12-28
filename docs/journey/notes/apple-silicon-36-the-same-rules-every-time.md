# The same rules, translated every time

27 December 2026, boot test 0.0.41

After the twelve versions we looked for time that every app loses, not only Terminal. We sampled a start of Web Browser about twice in each millisecond and asked for each program what it was doing.

One name came up in twenty programs: `compile`, in `libsandbox`. Apple writes down what each service may do in a small language with many brackets. When a service starts, it reads that text, runs it through an interpreter, and hands the result to the kernel.
That takes 10 ms, 25 for the window server. It's the same text each time, on a disk that can't change, and so the result is the same, too. Nobody notices this on a Mac that starts once a week. We start one for each app.

**How much is it worth?** We patched one function in a copy of the libraries, so that no service had any rules at all, and measured. An app came 56 to 78 ms sooner. That was no way to ship it, since the rules are there for a reason, but it told us that the work would pay.

**How do we keep the rules and lose the work?** The library that enters a sandbox doesn't have the translator built in. It opens it by its path, `/usr/lib/libsandbox.1.dylib`, and that path is a piece of text in the big file with all of macOS's libraries. All twelve versions have it, with the
same neighbors. On our disk the text now names a library of ours. It looks whether an earlier VM has left the result for the same name and the same parameters. If not, it asks Apple's translator and leaves what that says for the next VM. The kernel gets the same bytes either way.

**Four tries until the first service started:**

1. The loader refused our library: our compiler on Linux writes the list of borrowed functions in a way that Apple's own kind of program can't read. We rewrite that list now.
2. The same again, because of one pointer in the library's data. The pointer went.
3. The library loaded, and one service gave up after 45 ms. All others waited for it, even `ls`. It took a while to get any word out of that VM. The one line that helped was "sandbox_apply: symbol not found": we hand on only what we had written ourselves.
4. Now it hands on all the rest of Apple's library, and twenty services left their results, 72 KB in all.

| 27.0, from the click to the picture, middle of five | before | with the kept rules | and what macOS keeps of the app's own rules |
|---|---|---|---|
| Web Browser | 991 ms | 890 | 851 |
| Disk Utility | 926 to 947 | 847 to 855 | 803 |
| Terminal | 1322 | 1250 | |

It's a cut for every app and every service that has rules, whoever wrote it.

**Where it stands:** it runs in 27.0. In 26 and older the first service crashes with our library in it, and we don't know why. Before we could try 27.3.1, the session on Pedro's Mac ended. So the cut is in 0.0.41, but off.

**Two dead ends beside it.** The program that draws the VM's own menu bar starts at the same moment as the app and has work to do. Without it, or started later, nothing got faster. And the app itself translates a keyboard layout from its text for 27 ms at each start. macOS has a place where it could
keep that, but in recovery it doesn't write there, and we don't know why yet.

**A mistake of ours that cost Apple's servers 1.8 GB:** two of our test starts used a disk with an older recipe. The app then does what it should: it fetches the system anew. We saw it only in the log. Now the name of the file for a partial download is taken by a folder in each of our test caches, so
such a start stops at once.

**And one that ended the night:** at 10:28 the Mac stopped answering. The tunnel was up, the session behind it wasn't. We think it was us: to save time we had ended some test starts by force, and then the VM behind them goes on for up to 20 minutes. The Mac's load had doubled within the hour. A session has a
limit for memory, and past it everything in it ends, as it should. That's a guess until we see the log. A VM now ends with the program that started it, also by force.
