# Small things of the same night

*28 December 2026.*

- **11.2.3's trust service ended at once**, "nil URL argument", and Terminal waited for it. It wanted a folder in `/Library/Keychains` that its own sandbox doesn't let it make. 11.1 and 11.6 cope with that. The disk has the folder now.
- **A driver for Intel in an Arm kernel.** 11.0.1's Bluetooth driver names Apple's ACPI family, which has no program for Arm. Leaving it out made the join fail, so it goes in as a part without a program.
- **Compressed files of 11.0.1's image** couldn't be read by the app, though our test tool could: a patch had never reached the repository. The app and the tool had been two copies of the same code.
- **A wrong list of trusted programs** (27.3.1's on 11.3) stopped the kernel after 37 ms with a panic. Our own scripts had mixed the versions' folders up.
- **The Mac fell asleep in the middle of it.** The app kept it awake only while it had power from the wall. It now does so on battery too, down to 20 %, and says afterwards if the Mac slept and why.
- **Safari on 12.0.1 opens and never shows a page.** The page's server is asked for it, answers, and nothing is drawn. Open.
