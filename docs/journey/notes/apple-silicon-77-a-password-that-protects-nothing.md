# A password that protects nothing

2026-12-29, Apple silicon, macOS 27.3.1 in full

2.6 of the 3.1 seconds until an app's window pass before the user is logged in. We let the system write down everything it did in that time and looked only at the holes.

The biggest one was in the login of our test user, 413 milliseconds. macOS keeps a password as the result of 158,730 rounds of arithmetic, so that a thief needs long for each guess. The check needs just as long. And the login begins with a check that has to fail: it tries the empty password, to see whether the user has one at all. Then it tries the right one, and another part of macOS does the same again.

Our test user's password stands in the open in our scripts. It guards a disk that is thrown away after each run. So we gave its record one round. The first try didn't last: the directory service keeps a copy of the record and wrote the old one back as we ended it. Now it stands still during the change and gets no chance to say goodbye.

The second hole was a step for Macs that a company manages. It looked for the company's settings, 130 milliseconds, and there is no company.

With both gone, Terminal's window exists after 2.16 seconds instead of 2.59. We were sure of a third cut: the window server starts late, only when the login window asks for it, so we woke it early. That gained nothing on top. And the whole desktop doesn't care about any of it, because 450 services fight for the processors there.
