# Why our helper seemed faster than a graphics card

28 December 2026. On 11.3 Terminal opened in 1.05 s with the plain screen and our copying helper, and in 1.52 s with the virtual graphics card. The owner asked to write down why a card should be slower.

**It isn't. The test was wrong.** The app keeps the shaders that the Mac compiles for the VM, so that only the first start pays for them. The test scripts emptied that folder before every start, a habit from the days when they measured first starts. Six starts each, in turns:

| | from the click to the picture |
|---|---|
| helper | 1.05 s |
| card, compiled shaders kept, as in the app | 1.10 s |
| card, shaders thrown away each time | 1.54 s |

So 0.44 s are the Mac compiling: 0.05 when the card is made, 0.10 before the app's first window, 0.30 before the first picture. What remains is 0.05 s, for making the card and for the window server's talk with it. Three times as many points on the screen cost nothing that could be measured.

**At work the card wins from the first moment**, with those three times as many points:

| | helper | card |
|---|---|---|
| from written text to the picture on the Mac | 60 to 68 ms | 42 ms |
| a moved window | 49 pictures a second | 59 |
| processor time of the VM while a window moves | 0.96 of a processor | 0.29 |
| processor time of the VM while text scrolls | 0.82 | 0.21 |
| the window server's own part of that, 4 s of scrolling | 2.6 s | 0.08 s |

Scrolling shows 25 pictures a second with both, because Terminal draws no more often.

**What to remember.** Ask of each figure what the test did before the start, not only what it did after it.
