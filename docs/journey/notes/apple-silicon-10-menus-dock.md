# The app's menus, its Dock, and windows that overlap

2026-12-25, written for boot test 0.0.16.

- **Menus:** the guest's app shows its menus on a display that nobody sees, so the Mac's menu bar stayed bare. A helper now reads them the way screen readers do
  and the host builds the same menus natively: titles, marks, shortcuts, disabled entries. A choice goes back to the app.
- **A closed door on the way:** accessibility answered -25211, "not allowed", because nobody can tick the box in System Settings here. An entitlement for it in our own helper opens
  it. After that it says -25204 while an app is still starting, which only means "ask again".
- **Hide and Hide Others** act on the Mac's side. Sent to the guest, they would hide a window that the Mac goes on showing.
- **Zoomed windows under the Dock:** the guest has no Dock, so it gave a zoomed window the whole screen. Its window server takes the place of a Dock from any program: with one of
  100 points at the bottom, the free place shrank from 770 to 670 points. The host tells the guest where the Mac's Dock really is.
- **Overlap:** each window was a cut-out of the guest's screen, so a covered window showed the one in front of it. Now each covered window keeps its own picture, and only
  the parts that show are brought up to date.
- **How it was tested without the slow guest:** a program plays the guest and feeds made-up windows and menus to the real host code on a GitHub Mac. 13 checks, all right on
  25 December at 23:24 UTC. The covered window held 4,800 of 4,800 sampled points of its own.
- **The app's own Dock entries, such as New Window, are still open:** apps hand them to the Dock when asked, and the guest has none. A stand-in took the Dock's name, and Terminal signed in
  with it at once (message 96519). Asking it for its menu (message 97005) is the next step.
- **Terminal's real menus:** read in full inside the emulated VM on 26 December at 00:11 UTC, down to its profiles under New Window. The first question came too early and got no
  answer, and nobody asked again, which would have left the menu bar bare. The helper now asks until the app answers.
- **The display went to sleep:** found in the same try. After about 13 minutes without input the guest switched its display off, as any Mac does, and every window on the Mac would have gone black.
  The helper now holds the display awake, the way a video player does.
- **A trap in the test rig:** an app needs minutes for its first window under emulation, against a second or two on a Mac. Terminal took 8 of them, and four tries
  were lost to checks that asked too early.
- **Another trap, which looked like a crash:** three times an app was gone some minutes after its start, without a word. It hadn't crashed. The rig gives each command 180 seconds, and our agent
  ends everything that an overdue command started, the app included. Apps are now started by a command of their own that returns at once.
