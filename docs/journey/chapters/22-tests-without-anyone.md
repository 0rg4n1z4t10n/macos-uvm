# 22. Tests without anyone

28 December 20:00 to 30 December 03:30 UTC. The owner's first priority since the evening of the 29th: every macOS since 10.7, Recovery and full, with its apps, tested with nobody watching. Figures are *reports*. Notes: [picker-01 to 03](../notes/picker-01-one-window-for-nineteen-versions.md), [90, 91, 93, 94](../notes/apple-silicon-90-tests-without-anyone.md), [versions-05](../notes/versions-05-every-app-of-27.3.1.md).

## One window for every version

Boot Test 0.0.48 got a window that starts any version, its Recovery or, from 0.0.49 on, all of it, or one of its apps. By 0.0.61 every release stood in one list: each public build for Apple silicon that Apple offers, and 10.7 to 10.15 for Intel.

- **Two VMs at once** had failed for want of names, not of hardware: one temporary folder for all, deleted at the end of each start.
- **"The whole Recovery" shut itself down after 4 s.** Apple's start page opens an assistant that asks Apple whether the Mac is activated. That check protects stolen Macs, so we leave it alone, and the window offers Recovery's apps one by one.
- **Room.** Making a finished system of 17 GB took 45. The download is given back piece by piece while it is unpacked now; 14.0 was made in 26 GB.

## Every program of macOS 27.3.1

204 come with it. A program of ours in the VM opened each, looked at its window as a picture, asked its menu bar, gave it a small job and told it to quit.

- None crashed in the run that counts, after two faults of ours were cured ([chapter 21](21-faults-that-nobody-sees.md#the-last-page)).
- Three rounds of corrections later **44 apps do a job of their own**, from a sum in Calculator to an unpacked archive. 16 of the first jobs had failed because of our list, and macOS was right each time.
- 14 need an account, a camera, special hardware or an iPhone. The table says "not tested", not "passed".

## The button

Pick versions, walk away, come back to one file. That took an evening. What it showed took longer.

| The test said | It was |
|---|---|
| Half of Recovery's apps draw nothing | Their windows were transparent until somebody tells the window server to begin. The app does that, the test didn't |
| Terminal and Finder fail late in a run of eighty apps | They pass in a new VM. A failure is tried again in one, and counts as unsteady if it passes there |
| Mail, Notes and Photos end by themselves | The test pressed Escape, and that turns down a welcome |
| Safari hangs in four Intel recoveries | A real fault of our start, a missing keychain ([chapter 19](19-intel-as-fast-as-rosetta.md#a-question-on-the-screen)) |
| Disk Utility of 11.7.11 lists no disk | A real one. Apple's disk service cuts four letters off a disk's name, "disk", and expects a number. Ours lay in memory and was called `md0` |

On the night of the 29th the owner pressed it, with 0.0.62. **All sixteen Recoveries of Apple silicon started**, and nine Intel ones, 10.7.5 to 10.15.8, went through by themselves: 108 apps opened, four failed.

![Terminal alone in Intel recoveries of 10.9.5 to 10.12.6](../pictures/31-intel-recoveries-terminal.png)

*Terminal alone in the old Intel recoveries*

What the tests can't do yet: the pictures are kept, and nobody but a person says whether they are right.

## Borrowed drivers, on by default

On 30 December the owner decided what [chapter 16](16-macos-11-to-27.md#114s-drivers-in-older-systems) had left open: 11.4's graphics drivers in macOS 11.0.1 to 11.3.1 are "On by default, keep it documented and let the user disable this patch at their command".

- **On** is said in the first lines of the log and in the name in every table: `11.3+graphics-11.4`. **Off** is another folder, in which no file of another system ever was.
- The two libraries that Metal needs come out of a cache of 2.3 GB, of which 5 MB are read. For releases that Apple only offers as whole updates a Linux machine works out once which pieces hold them: 52 pieces, 77 MB of 11 GB. In all 33 releases of macOS 11 they agree with the cache word by word.
- **A release gets them only after a real Mac has drawn with them:** 11.0.1, 11.2.3 and 11.3, and 11.7.11 with its own release's files. 11.1, 11.2, 11.2.1, 11.2.2, 11.3.1 and 11.4 to 11.7.10 haven't been tried and start as before. Boot Test 0.0.67 can compare each with and without, eight starts in turns; its results aren't in yet.

**Half the size.** With the card, 11.7.11's windows were half as large as they should be. An evening went into telling its window server otherwise. Then we asked the driver how fine the display is. It didn't say "I can't tell" but "not found", so it had looked for something: a number in the device tree, which we write. With it, four seconds of scrolling cost 0.10 s of a processor instead of 0.40, at four times the pixels, and the start 0.06 s more.
