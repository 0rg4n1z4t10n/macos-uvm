# Apple silicon: recovery as the base, network, layers

2026-12-24 to 25, boot tests 0.0.7 to 0.0.9 on the M5 Max.

- **What we did:** the encrypted recovery system for virtual machines, opened with Apple's own tool and Apple's key service, became the base on our
  own disk device. Added: network card, extra disks as layers.
- **Result:** first command after 141 to 150 ms, 45 of 45 starts answered. Two layers cost nothing we could see. A web page came after 593 to 621 ms;
  about 175 ms of that is curl's own start.
- **35 ms too many:** the first command took 35 ms, later ones under 5. The log showed the library cache being mapped twice, once for our plain arm64
  process 1 and once for Apple's arm64e programs. Process 1 as arm64e brought the first command to 3 to 7 ms after the agent is ready. Part of the
  work only moved forward: the whole start got 10 to 15 ms shorter.
- **All protection on failed three times.** We answered the kernel's question for a default user key with 0. To XNU, 0 means "don't sign", so each arm64e program
  died at its first signed pointer. Emulation hid it, because there all processes share one set of keys. Found by reading XNU's source; with another
  number it has answered on the Mac since 0.0.10.
