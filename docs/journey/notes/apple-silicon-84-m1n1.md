# m1n1 before Apple's kernel

29 December 2026. m1n1 is the first program that Asahi Linux runs on a real Mac, between Apple's boot loader and everything else. The question was whether it also runs in our VM, and whether macOS still starts after it.

Both, at the first try. m1n1 goes where the kernel would have gone, sets up the processor, prints to its serial port, finds nothing to do and asks for work. Our monitor tells it to start Apple's kernel with the kernel's own arguments. Recovery of 27.3.1 then answers the same first command as always.

| 27.3.1's Recovery | first command | m1n1 is told to go on |
|---|---|---|
| without m1n1 | 0.36 s | |
| m1n1 1.9.9 | 0.64 s | 0.54 s |
| m1n1 2.0.1, three starts | 1.60, 1.60, 1.64 s | 1.49 to 1.50 s |

A part of m1n1's time runs beside things that a start does anyway: the graphics card and the memory that is read ahead take 0.4 s.

It's no faster way to start, and wasn't meant to be one. What it's good for is what m1n1 was made for: looking at each access of the system from below. For that it needs a hypervisor's rights inside the VM. The M5 Max grants them ("this Mac says yes, switched on"), but m1n1 stops early there, at address 0x200, most likely because an exception came before it had said where exceptions go. That part is open.
