# Always the first time

27 December 2026, boot test 0.0.37

By the end of the night Terminal took 1.15 s from the click to its picture, and 0.4 s of that was Terminal computing without a pause. We had written it off: a program builds its interface, and we don't change programs.

What we had seen were only the innermost functions, lots of text layout and lots of small objects. That looks like drawing a window. We had tried to follow the calls outwards, but most chains tore after a few steps, so nobody saw who had asked.

So the monitor learned to read whole chains. It stops the processor for a moment from outside the VM, takes the frame pointer and follows it through the guest's own page tables. macOS doesn't notice, and nothing runs in the VM for it.

**The first full chain said it in plain words:** `importDefaultSettingsOverwritingExisting`, and under it `sharedPreferencesController`, `window`. Terminal was building its Settings window. The big one with all the tabs, which nobody had opened and nobody
saw. After that it imported Apple's profiles, one at a time.

It does that when it has no profiles yet, on the very first start on a new Mac. And once more on the second, because a version number is only written then. From the third start on it never does it again.

Our VM is new every time. So Terminal was new every time.

**The way out was already in Terminal's own hands.** We let it start twice, keep the settings file that it writes, and give each later VM a copy. 1234 ms became 830. The pictures look the same.

**What we take from it:** "the program needs that" is a claim about who is asking, and we hadn't looked. Now each thing that runs in a start gets the question whether an ordinary Mac does it every day, or only on its first one.

**Not proven yet:** the gain in the app itself, outside the experiments session. And we don't know yet what other apps do on their first start only.
