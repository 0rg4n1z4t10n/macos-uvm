# A black window, a second pointer and a hidden file (26 December 2026)

Three finds from one evening in a running virtual machine on the owner's Mac.

**The black window at closing.** We had looked for it in our own drawing, and then covered it with a spinner. Pictures of the guest's screen, 28 a second, showed what it was. macOS shrinks a
closing window a little and fades it, and in this fade the window server draws it black for about a tenth of a second. The window is still in the list then, so we showed it. With
`NSAutomaticWindowAnimationsEnabled` off in the guest, the window and its picture go in the same frame. The Mac adds its own fade. The spinner had nothing to do with it, so it stays only for
windows that open slowly.

**The second pointer.** A program can hide the pointer, and we did at the start. macOS shows it again each time another program starts. So one call isn't enough: the guest's side looks at
every step whether it's visible.

**The hidden file.** Safari wants the folders of the frameworks that recovery left out, and Apple keeps those in a second place. We put links to all of them on a disk over recovery's own
folder. Five of them exist in both places, and we took Apple's second copy. The one of QuartzCore holds one file and nothing else, and the window server ended before the first window with
`metallib_url != nil`. Apple meant both places to be read together. Now recovery's folders stay, and the app compares each disk with what it covers.

Safari then ended twice more. It reads the order of the share menu from a file that is in neither place, and it asks whether Touch ID can be used, which in recovery is an unknown question
and an exception. The first got an empty file of ours. The second goes away once programs hear that this isn't recovery.
