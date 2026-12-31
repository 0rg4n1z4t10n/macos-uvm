# 18. Below zero

31 December 2026, the evening. All of macOS 10.15.7 went through the automatic tests for the first time, with 55 apps. One of them, Chess, took the whole virtual machine with it: a second after its icon was opened there was no picture, no clock and no word from the kernel.

**It looked like a lost interrupt.** The guest's own threads all waited for the disk or for a timer. In one snapshot the disk had even called, and nobody had come. We spent an hour with the paths that interrupts take, found a small gap in one of them and closed it, and it had nothing to do with Chess.

**The number that settled it had been in the log all along.** Next to each processor stood what it had last asked of our side. For the first one it was not "wake me when something happens" but "translate this piece of code", and it said so for a minute and a half. We had read the number wrong by counting a list by eye. It was no sleeping machine. It was one that worked as hard as it could, and the three others waited at the door.

Then the report learned to say where our own threads were. One of them was in a function that looks for the beginning of a program: from a page of code downwards, page by page, until there is something that looks like a program's first lines. Chess has a second program inside it, the one that plays, and that lies at the very bottom of its address space, where hardly any program lies. The search came to address 0, took one more step down, and was at the top of all addresses, with 16 billion billion to go.

Two lines cure it. The test that was missing puts code in the first 64 KB, and hung just as Chess did.

What it teaches: when a machine is silent, first ask whether it sleeps or works. And a loop that counts down must know about zero.
