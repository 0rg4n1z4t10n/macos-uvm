# A promise taken back

27 December 2026, boot test 0.0.36

Since 0.0.31 the VM's graphics card runs in our own process, because only there can the compiled programs be kept. That took 1.5 s off Terminal's start and cost the soft look: menus and panes were opaque. Apple's framework has
newer levels that can do it, but in our process each of them failed. One said "Task size too large" for every drawing command, another ended our program. We had written that off as something only Apple's own process may do.

This time we asked the framework itself, with a small tool that prints which functions a function calls and which numbers it compares, and never its code.

**The first answer took one look.** The function that makes a "task", the graphics memory of one program in the VM, compares its size with 32 GB, unless the task goes to Apple's separate process. A few bytes further on in the same object
lies a flag called `_supportsLargeUserTasks`. The VM reads it and believes that it may ask for more. So the framework promises something that it then refuses. We set the flag to no. The VM asks for less, and gets it.

**Then the program ended, with a trace.** The place was a function that the framework's class for "our own process" simply doesn't have. Its parent class has it, and there it is one instruction long: stop. But the class has another function with
nearly the same name and one more argument, "needs to write". It returns the same thing. Four instructions of ours connect the two.

A window over colored stripes showed them through its menu again, softly. Terminal's start took 1149 ms, against 1151 without.

**What we had wrong:** we had also blamed the card for the empty 3D drawings in web pages. The library for them isn't on a recovery system at all. Our test had never told "drawn wrongly" from "never drawn". Now it reads a pixel back and shows
the error's number, and the number said that the context was gone before the first line.

**Not proven yet:** 3D drawings in Safari at this level, and any version of the framework but macOS 26.7's. If its parts look different, the card goes back to the old level by itself.
