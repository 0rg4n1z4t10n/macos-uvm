# Shapes, a clipboard with a promise, and the green button (26 December 2026)

**Shapes.** A menu, a popover with its arrow and a dialog each came as a rectangle with a black border. The window server can give a picture of one window with its transparency. Where that is more
than about half of the strongest value, the window has its body, and the rest is shadow. This outline goes to the Mac as a small picture, and the Mac's window wears it as a mask and draws its own
shadow. A dialog hangs on an invisible window, not on the one it belongs to, so its parent is looked up through that one.

**Clipboard.** The Mac tells the guest only which kinds of content there are, and only while a window of the virtual machine is in front. The guest puts a promise on its own clipboard. When a
program there pastes, macOS asks for the content, and only then it's read on the Mac. What a password manager marks as secret isn't even offered. In a remote session there's no clipboard at all.

**The green button** starts a full screen inside the guest, which nobody sees. Now the click is caught, and the Mac gives its own window a full screen and tells the guest the new size. A program
reads the room beside the Dock when it starts and keeps it, whatever we tell it later. So the guest's screen becomes a little larger than the Mac's for as long as this lasts. That part hasn't run
on a Mac yet.

**Dead ends.** The yellow button of Terminal and Web Browser stays gray. We took the variable away that marks recovery (`__OSINSTALL_ENVIRONMENT`), and it changed nothing in either. Calculator's
missing symbol was no drawing fault: recovery has a shorter list of symbols, so the Mac's own list goes in as a disk.
