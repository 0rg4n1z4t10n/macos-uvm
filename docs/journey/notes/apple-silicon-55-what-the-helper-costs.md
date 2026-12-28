# What the helper costs, and where the time goes

*28 December 2026, on the owner's M5 Max with 11.3, power mode not known.*

The owner asked whether copying the window server's picture to our screen is as fast as drawing natively. We hadn't measured it, so the answer was no, not known. Now it is.

| | pixels per change | from macOS's report to the finished copy |
|---|---|---|
| typing | 28,000 to 59,000 | 1.4 to 3.2 ms |
| scrolling, usual window | 210,000 | 2.0 to 2.1 ms |
| scrolling, 230 x 70 characters | 1,640,000 | 8.9 to 9.6 ms |

macOS reports a change about 14 ms before the moment for which it draws. So typing and usual scrolling are done before macOS itself would show them, and the large window is about on time.

Our copy was the smaller part: 1.2 of 9 ms. The rest is asking macOS for the picture. One step of ours was needless, drawing the picture once more to be sure of its form, and is gone.

The dear part is another one. In five seconds of scrolling the large window, macOS's window server used 2.44 s of processor time to draw without a graphics card, and our helper 0.17 s.

A try to do without the helper: 11.3 has Apple's own driver for a VM's graphics card, without the half that programs load. Its window server sees the card, doesn't open the card's screen, and draws on a made-up one as before. The VM's screen stayed black.
