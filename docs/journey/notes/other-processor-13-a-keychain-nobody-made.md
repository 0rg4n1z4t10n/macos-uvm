# 13. A keychain nobody made

29 December 2026, late. Pedro pressed the one button in Boot Test 0.0.62 for the first time, and nine Intel Recoveries, 10.7.5 to 10.15.8, went through by themselves: 108 apps opened, four failed. All four were Safari, in 10.10.5, 10.11.6, 10.12.6 and 10.13.6, and all four "hung".

The pictures said something else. In front of Safari stood a question, "A keychain cannot be found", and behind it the text that the test had typed. The first thought, some hours earlier, had been that the test should wait longer and answer Cancel. That would have made the line green and hidden the fault.

The next thought was half right. Apple's own start script, `/etc/rc.install`, makes an empty keychain for root before it opens anything, and we take the start over from that script before it gets there. So our start ran those lines of Apple's too, and Safari asked as before. A look inside the VM showed the keychain in its place and macOS saying "A default keychain could not be found" beside it.

Apple's "macOS Utilities" logs in to that keychain before it opens Safari, so ours did that as well, by the same call. Its answer was an error with a name: this keychain does not exist. That was the clue. Apple's public source of the Security framework says that a program in the session of the system, where everything in a Recovery runs, does not look for its user's keychain at all but for the system's, `/Library/Keychains/System.keychain`. Nobody makes that one in 10.10 to 10.13. From 10.14 on Apple's script does, and there Safari never asked.

Now our start makes it for the older ones too, by the command that Apple uses later. Safari does its job in 10.10.5, 10.11.6 and 10.12.6. By this reading Apple's own Recovery of those releases asks the same question; nobody has looked.

10.13.6 went on asking, for a third reason: there our lines stood in `/etc/rc.cdrom` behind the `launchctl` that loads the services, and the script never gets past that. The test had shown it all along, by waiting five seconds for a mark that never came. The step is a small service of its own there now.

What it teaches: a question on the screen is a finding about our start, not about the test. An error's number is worth looking up before the next try. And a step that says nothing when it does not run looks just like one that does not help.

*Added later: the engine in Boot Test 0.0.62 to 0.0.65 could put a few bytes in the wrong place ([note 15](other-processor-15-a-few-bytes-in-the-wrong-place.md)), so a failure of an Intel version from those builds that comes and goes counts only once 0.0.66 shows it too.*
