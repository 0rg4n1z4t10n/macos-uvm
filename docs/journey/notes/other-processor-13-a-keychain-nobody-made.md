# 13. A keychain nobody made

29 December 2026, late. Pedro pressed the one button in Boot Test 0.0.62 for the first time, and nine Intel Recoveries, 10.7.5 to 10.15.8, went through by themselves: 108 apps opened, four failed. All four were Safari, in 10.10.5, 10.11.6, 10.12.6 and 10.13.6, and all four "hung".

The pictures said something else. In front of Safari stood a question, "A keychain cannot be found", and behind it the text that the test had typed. The first thought, some hours earlier, had been that the test should wait longer and answer Cancel. That would have made the line green and hidden the fault.

Apple's own Recovery has no such question, and one line in its `/etc/rc.install` says why: "Add and unlock a keychain for root." It makes an empty one with the command `security` before it opens anything. We take the start over from that script before it gets there, for Terminal's sake, and so nobody made it. Now our start runs Apple's own two lines, read out of Apple's script in that release, beside the first window.

What it teaches: a question on the screen is a finding about our start, not about the test. And when we leave Apple's script early, what comes after that place in it has to be gone through line by line.

Going through it, in the seven releases from 10.8.5 to 10.15.7: after our place the script still notes the start time in the log, makes the keychain, from 10.13 on asks the Mac not to sleep for two hours, and then goes into the loop of language window and installer. The keychain was the only thing that an app could miss.
