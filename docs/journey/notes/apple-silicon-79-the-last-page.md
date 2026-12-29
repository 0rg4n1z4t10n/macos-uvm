# The last page

2026-12-29, Apple silicon, macOS 27.3.1 in full, all bundled apps

The test of all 204 apps went well for half an hour. Then Terminal hung, which had opened a thousand times before. Then everything hung.

They were waiting for an icon. The service that draws icons had crashed 18 times, and macOS lets such a program rest for longer each time. We knew that crash. The evening before we had tried nine guesses and put it aside, because it "starts again by itself".

**Reading eight crash reports side by side** showed what one doesn't. The damage was found in all kinds of places, but four times while a block was handed back that had been lent to the graphics card. So we lent blocks to the card ourselves, 120,000 times. Nothing broke.

**The guard that found nobody.** Apple has a memory guard that stops a program at the instruction that writes wrongly. Under it the service lived. So no instruction of the program was the culprit. Something outside wrote there.

A small library of ours in the service then noted how it lends. Not as "shared", as we had, but as "managed". One changed number in our test, and it lost 20,000 writes in a second.

**Why.** For managed memory the virtual card keeps a copy and writes it back in whole pages. A block rarely ends where a page ends. Whoever lives behind it gets their old values back.

**The cure that was too good.** No copy at all: the Mac has only one memory. Faster, simpler, all tests passed, and I had already told others that it was done. Ten minutes later the VM's kernel panicked under real apps. The guest takes such pages back between two uses, and nobody had told the card.

**The cure that stayed** keeps Apple's order and one more copy: what was there when we fetched it. Only what the card has really changed goes back. The first form missed the case in which the card's copy is dropped at the same time, on purpose, out of caution. That was the only case the icon service uses. The second form judged by a page's looks whether it was still the same one, and was wrong now and then. The third asks the Mac, which knows.

What we take from it: a fault that "heals by itself" isn't small, it's only not yet expensive. And a cure counts after the load, not after the test that led to it.
