# Four ways that brought nothing, and three numbers too many

26 and 27 December 2026, the owner's M5 Max, boot tests 0.0.29 and 0.0.30.

After the correction of the clock ([note 22](apple-silicon-22-counting-from-the-click.md)) Terminal's picture came 3.8 s after the click. We had four ideas to make that shorter: map macOS's disk into the VM's
memory, leave out three of launchd's small tasks, give the kernel a shorter list of drivers, and all three together. The app got an entry that starts Terminal thirty times, in turns.

| Middle of five starts, ms | As it was | Disk in memory | Fewer tasks | Short list | All |
|---|---|---|---|---|---|
| Low power mode | 5605 | 5565 | 5396 | 5461 | 5398 |
| High power mode | 3755 | 3774 | 3747 | 3758 | 3725 |

No clear gain anywhere, and one lesson: the Mac's power mode counts for more than all of them. Since then each figure needs its power mode beside it.

**Two of the four were right all the same.** Terminal's own part swung by up to half a second from start to start, for a reason we didn't know yet, and hid them. Once that was gone ([note 25](apple-silicon-25-compiled-twice.md)),
fewer tasks saved 0.1 s in eight of eight rounds, and the short list 23 ms of 129 to the first command, sooner in 20 of 20 pairs. A result of "nothing" only says that the gain is smaller than the noise.

## A sandbox on the owner's Mac

Asking the owner to test each idea is slow, and he asked us to be independent. So the app got a session that he starts by hand: our programs run on his Mac in macOS's sandbox, for hours that he picks, with one folder to
write to and no way to his files, network, screen or keychain ([note 23](apple-silicon-23-a-sandbox-tried-from-inside.md)). Before it opens it tries to break its own limits.

**On his Mac it refused to open.** Three numbers could be read there: the Bluetooth address and the serial numbers of the disk and the battery. GitHub's Macs are virtual and have none of those, so the test had passed there. The
rules forbade kinds of devices, and on a real Mac other kinds carry the same facts. Now they name the facts that may be asked for, and nothing else can be read. The next build opened.

**One limit was wrong in itself.** At most two VMs were allowed, and what we counted was programs with the right to run one. The little program that shows an app's window had that right, without need, and was ended near the
end of most starts. No VM was lost. Three of twenty measured starts lacked their last step, so we took the round again. That program no longer has the right.
