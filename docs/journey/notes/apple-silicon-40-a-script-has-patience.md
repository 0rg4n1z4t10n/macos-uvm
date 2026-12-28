# A script has patience

27 December 2026.

0.0.42 keeps the sandbox rules that macOS translates at each start. In our experiments every app gained up to 0.15 s. Then Pedro opened Web Browser twice, and his log said "rules-all couldn't be kept for the next starts". His second start took 0.78 s, as if we had done nothing.

Nothing was broken. We take such results only from a start that no person has touched, so that nothing of a person's can get into a later VM. And we took them four seconds after the first picture, to have those of slow services too. Our scripts open an app and wait. Pedro opened it and used it.

It was worse than one lost try. The app took the rules only at a start that also had other things to keep, and those had been kept. So it would never have tried again.

A second look found a third fault: when the Mac's window loses the keyboard, our program lets go of all modifier keys in the VM, in case one is stuck. The VM took these for a person's typing. Changing to another window was enough.

Now the rules are taken at the first picture, before anybody can do much, and again one and four seconds later as long as nobody touches the VM. Every start asks whether macOS had to translate anything anew, so what was missed once comes with the next start. Only pressing counts as touching, not letting go. The rule itself stays as strict: the VM checks for a touch before and after it hands anything out.

The new test plays services that start at different seconds and a person who clicks in between, with the very line of shell that runs in the VM. We should have had it before, since all our measurements had come from the one user who never clicks.
