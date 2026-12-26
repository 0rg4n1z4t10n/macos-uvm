# A sandbox, tried from the inside

26 December 2026, macOS 15 on a GitHub Mac, nine tries in one job of 16 minutes.

To run experiments on the owner's Mac we wanted a place that can use the hypervisor and the graphics card, and nothing of his. We wrote rules for macOS's own sandbox, and a program that
tries to break each of them. The hypervisor, Metal and windows work inside. What we had wrong, and would not have found by reading:

- **"Refuse everything by default" doesn't cover everything.** The settings of the firmware stay readable, with the number of the boot disk in them, until a rule names them (`deny nvram*`).
- **A list of forbidden words misses some.** "serial" and "UUID" were on it, and the chip's number was still there as "unique-device-id". Now the rules name the few things that may be read, and the test
  looks for the Mac's real numbers in all that the tools give out, whatever they're called there.
- **"May it do X?" is not a proof of who it is.** We told our own programs from others by one secret name that only our rules allow. A program in a sandbox that allows every name would have passed too,
  and we would have ended it. It takes a second name that ours may not use.
- **A test can be right by luck.** "Everything ends when our side is killed" passed twice while the test had killed the wrong process.

One gap stays: a program of the same user can ask the kernel with which arguments, and often which environment, another program was started (`KERN_PROCARGS2`). No rule we tried stops that, not even one that
refuses all such questions (`deny sysctl*`, `deny process-info*`, `deny default`, or the system call's number).
