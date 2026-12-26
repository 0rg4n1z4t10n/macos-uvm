# A menu bar at infinity

**Seen.** In the whole-screen view the VM's own menu bar was there, with the right titles, and clicks on it did nothing.

**Found.** Accessibility gives the place of a program's menu bar. Under recovery every app answers with an infinite place, though the widths of the titles are right. So no click can land on a title. Asking the
app to press a title answers with success, opens nothing, and leaves that menu without entries until the app starts anew.

**Tried and dropped.** Pressing titles by way of accessibility (the last build had that, untested), and clicks sent to the app at the place where the title is drawn.

**Works.** The widths are enough: the first title starts 10 points from the left and the others follow. A second program in the VM opens a menu of its own there, with the entries read from the app, slides to the
next title with the pointer, and tells the app which entry was chosen. It has to be a program that macOS never puts in front, otherwise the app loses the front and its entries turn gray.

**Lesson.** A call that answers with success isn't one that did something. The menu's entries before and after would have shown it at once.
