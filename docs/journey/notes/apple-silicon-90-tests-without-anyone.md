# Tests without anyone

29 December 2026, M5 Max. Boot Test 0.0.61 and 0.0.62.

Pedro asked for one button: pick versions, walk away, come back to one file. The parts were there: a program inside the VM that opens an app, looks whether it draws, lets it do a small job and quits it. What was missing was somebody outside who starts VMs, watches the clock, and doesn't give up at the first hang. That took an evening. What it showed took longer.

**Windows that nobody could see.** The first run said that half of Recovery's apps draw nothing. They did draw. Their windows were fully transparent until somebody told the window server to begin, which our app's window program does and the tests didn't. The tests were wrong and the apps were right, and that stayed the pattern: of the first fourteen failures in all of 27.3.1, most were the tests' own.

**A second try needs a fresh VM.** Terminal's and Finder's small jobs failed only late in a run of eighty apps, and passed in a new VM. So a failure is tried again in one, and counts as unsteady if it passes there.

**Room.** A finished system takes 17 GB. Making one took 45. A tester's Mac doesn't have that to spare thirteen times over, so the download is now given back piece by piece while it is unpacked. macOS 14.0 was made in 26 GB. Apple's archive tool reads its input through a pipe, which tells us how far it has come.

**The wrong clue.** 14.0 then stopped 0.2 s after its start: "waitForService (AppleImage4) failed". 13.6 had said the same when it waited for a settings store that the VM lacks, so the cure had to be wrong, or so we thought. We read what the function waits for, found a cipher chip, found that the VM has one, and got nowhere. Taking out half of the cure gave another message further down: "manifest constraint violated: spih". 14.0 also wanted the ticket's hash, as 13.6 had. With both it's at its first command after 0.72 s.

**A slash too many.** To read macOS 12's updates, the program had learned to look in their inner folder. macOS 11's plans already named that folder, and the two added up. 0.0.61 went out with it. A GitHub Mac that makes one Recovery of each kind found it a build later. Now it makes four of macOS 11 every time.

**Old Intel systems from the same button.** 10.12.6's and 10.8.5's Recoveries ran from the finished app, translated, untouched by hand: 10.8.5 passed everything that can be tested in two and a half minutes. In 10.12.6 only Safari failed.
