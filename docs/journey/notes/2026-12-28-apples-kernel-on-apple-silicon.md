# Apple's Intel macOS starts on an Apple silicon Mac

*Intel macOS on Apple silicon, 28 December 2026*

On an M5 Max, Apple's own recovery system of macOS 10.15.7, the Intel one, started in our VM at the first try and ran commands: 1.35 s to the first answer, of which about 0.7 s was the guest's serial port taking in what we typed, one letter every 17 ms. With 4 processors and with translations kept from an earlier start it works too.
Our own builds of the 10.9.5 and 15.6 kernels get to their first program and end in about 0.4 s.

**The one that failed.** With the model number of a Coffee Lake processor, launchd stopped at its first copy: `vmovups`, an AVX instruction. We had told the guest that its processor has no AVX. macOS looks at the model there and not at that answer, since every real Coffee Lake has it.
So the model now decides: from Haswell on, the guest gets AVX. The answer about the size of its registers was wrong for our VM on ARM as well, because it was read from a setting that only Intel Macs have.

**The key that is missing.** Our VMM warns that "macOS guests will not boot", as Apple silicon has no key for programs that Apple encrypted. This recovery has no such program (we looked at all 1,454), and to a shell it starts without. But the usual start, with a progress bar on a plain screen, ended after 25 s:
Apple's driver for that key had asked for it and stopped the system. That is copy protection, so we left it as it is and wrote down what works without it.
