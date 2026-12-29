# Every program of macOS 27.3.1, opened once (29 December 2026)

204 programs come with 27.3.1. A program of ours in the VM opened each, looked at its window as a picture, asked its menu bar and told it to quit.

- **None crashed while it was tested.** Two faults of ours came up on the way (the Apple silicon notes have them) and were cured before the run that counts.
- **"Doesn't quit" was mostly good manners.** An app with a welcome sheet open waits for an answer, on a real Mac too. The test now knows a sheet when it sees one.
- **"No window" was sometimes right.** Preview and QuickTime Player wait for a document. Given one, both did their job.
- **Our list of steps was wrong more often than macOS:** 16 of the first jobs failed because of us. Buttons have other names, TextEdit writes a capital letter by itself, Activity Monitor hides the kernel at first.
  A failed job now writes down what was on the screen instead, so that the second list is made from facts.
- **What we can't test isn't passed:** 14 apps need an account, a camera, special hardware or an iPhone. The table says so.

- **Three rounds of our list later, 44 apps do their own job,** from a sum in Calculator to an unpacked archive, on a VM without a network. The one that's left, Reminders, waits for our next correction. macOS itself was right each time.

Table: `docs/apps/bundled.md`.
