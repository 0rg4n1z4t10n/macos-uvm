# The UI test: root, a busy phone, and one missing service

23 to 25 December, solved. Logs: `vmm-logs/51729042549-xcode`, scripts 718 to 794.

**Seen:** unit tests passed from the first evening on. The UI test ended with `Timed out while loading Accessibility`, on quick and on slow Macs.

| Guess | What became of it |
|---|---|
| The phone is too slow to answer in time | Half right: it was the second cause, not the first |
| A file or service is missing in recovery | Nothing was |

**First cause:** the simulator ran as root, the only user in recovery. iOS's `backboardd` answers questions about accessibility settings. A
program that isn't the normal user asks it "as mobile". In root's simulator `backboardd` isn't the normal user either, so its main thread put the question to itself and waited
for the answer until it timed out, again and again. Found by looking at where its threads stood (`backboardd728.txt`). With the simulator run by a normal user the message is gone.

**Second cause, of our own making:** to save time 245 of iOS's 360 services were left out. The simulator's helper asks the service for paired watches,
`nanoregistryd`, before it reports that the phone is up, and waits without a limit. So app installs never began. That service stays on now.

**Third:** `Timed out waiting for AX loaded notification`, then, once, a test program killed after a minute. The first time the phone was drawing its widgets, the second time it had only just started.

**Proof:** 25 December 14:12, script 793: the phone's first start, 60 s of rest, unit tests, then the UI test passes in 338 s, most of them for the app's first launch; tapping and reading take 12. In 794 the
UI test began right after the start and was killed after a minute; the unit tests after it passed. So the scripts wait until the processors are calm,
and on 26 December it passed in two more VMs (808, 809), once in 144 s.

**Lesson:** "too slow" explained every symptom and was believed for a day. Asking each waiting program what it waits for gave the real answers, one after the other.
