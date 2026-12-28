# Two seconds of our own

27 December 2026

On the way to the browsers of the older versions a number didn't fit. Terminal opened in under a second on 15.6.1, and Safari took more than three. So we looked at what Safari was doing in its first second: nothing. It hadn't run a line of its own. It
waited for the program that sets up sandboxes, which waited for the keeper of the containers, which waited for the key store, which waited for us.

A real Mac keeps the key store's data on a small part of its disk, and a VM has none. Apple's driver waits for that part without end. In 0.0.17 we had made it say "nothing stored" after 2.5 seconds. Saying it at once had stopped process 1 in an early
build, so we chose a pause that was surely long enough, wrote down why, and moved on. Terminal has no sandbox and never noticed.

**The pause had cost every app in a sandbox two seconds, at every start, for ten days of builds**, in the one part of the program where nobody looked because the number was ours. We tried 1200, 600, 300, 100, 50, 20 and 1 milliseconds, and then no pause
at all. All of them start. Whatever stopped process 1 back then is gone, we don't know with which change, so 50 ms stay as a margin.

| | before | with 50 ms |
|---|---|---|
| Web Browser on 27.3.1 | 2988 | 839 to 882 |
| Web Browser on 26.6.2 | 3594 | 944 to 999 |
| Safari on 13.6 | 3142 | 909 |

Milliseconds from the click to the first real picture. It's the largest single cut since the first picture, and it's for every app with a sandbox, not for one.

**A dead end:** we believed for some minutes that a pause of 0 hangs, because seven starts in a row did. The setting 0 meant "don't change the driver", so they waited without end, as Apple's kernel does.

# The mover we had sent home

The browsers had two more faults, and both were ours again.

Safari on 12 to 15 crashed while it started. It asked for names from frameworks that recovery doesn't have. In recovery it doesn't need them, but nobody had told it where it was: Apple's launchd gives each of its programs the variable
`__OSINSTALL_ENVIRONMENT`, and our own helper, which starts the apps, never had it. Now the apps get it too.

On 14 and 15 Safari's first start still ended itself without a word, and the second one opened. We knew that from the full Safari on 27 and had written "recovery lacks the service that moves old files into the sandbox". It doesn't. The service is called
`ContainerMigrationService`, it's there from 14 on, and our own short list of services had left it out. It's back on the list, and the trick with the two starts is gone.
