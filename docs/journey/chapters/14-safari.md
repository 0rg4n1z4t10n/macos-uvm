# 14. Safari in a window of the Mac

25 December 21:44 to 26 December 04:17 UTC, boot tests 0.0.16 to 0.0.24, on Apple silicon. The notes of the stream that did this are in [notes/](../notes/), numbers 10 to 17.

"Session" means seen in the VM through the remote session of [chapter 12](12-remote-session.md), and not yet by the owner in a window of the Mac.

## Apps in a sandbox start

Web Browser, Calculator and Safari started and showed nothing. The chain, read from where each program stood: the app waits for its sandbox, that for the keeper of containers, that for the key store, and that for a storage which only a real Mac has.

- Answering "not there" at once is too early: process 1 then waits for ever.
- A time limit for the wait makes the driver stop the kernel.
- **What works:** the key store finds nothing stored after 2.5 s, by ten instructions in the kernel's memory. For all starts since 0.0.17.

**Calculator's window still didn't come.** It was open in the VM. The program that sends windows also sends the app's icon as one line of text; Calculator's has 67,300 characters, and the Mac's side took 65,535 and started over, 404 times.

**Web Browser said "You Are Not Connected to the Internet".** `configd` starts after our own program has set up the network, and throws away the route that it finds. It was shown by ending `configd` in a running VM: the route was gone two seconds later. Now `configd` sets the route itself.

With both, Web Browser on the M5 Max ran Speedometer 3.1 at 56.0 ± 5.2 and JetStream 3 at 479, one run each, with nothing from the Mac itself to compare with.

## Menus and the Dock

- **Menus.** The guest's menu bar is on a display that nobody sees. A helper reads it as a screen reader would, and the Mac's menu bar shows the same entries. A choice goes back to the app.
- **The menu of the Dock icon.** An app hands it to the Dock, and recovery has none. A small program in the guest took the Dock's name, printed what came, and asked Terminal as the Dock would: the whole menu, 82 KB, in 1.2 ms.
- **The yellow button.** The app asks the service behind Stage Manager and then waits for the Dock's word that its window has arrived. That one message, sent by us, was enough. The way back took 5 s until the answer carried the number of the app's request, then half a second. Terminal and Web Browser keep it gray, as they do in recovery on any Mac.

Nothing that we found describes these messages. They come from watching the apps.

## Two pointers, and black at closing

- **Pointer:** the guest draws its own into every picture. It is hidden now, again whenever a program shows it, and the Mac's pointer takes its shape.
- **Black for a moment when a window closes.** We looked for it in our own drawing for hours and covered it with a spinner. Pictures of the guest's screen, 28 a second, showed that macOS itself draws a closing window black for about a tenth of a second as it fades. With that animation off in the guest it is gone.

## Safari

It isn't in recovery. Its files and the full system's libraries come from the owner's own Mac and stay there.

| It stopped at | Cause | What changed |
|---|---|---|
| The window server ended before the first window | Links to the frameworks that recovery lacks hid five that it has. Apple meant both places to be read together | Recovery's folders stay, and each disk is compared with what it covers |
| Ended at the start | It reads the share menu's order from a file that is in neither place | An empty file of ours |
| Ended again | It asks whether Touch ID can be used; in recovery that question ends a program | It starts without the variable that tells programs that they are in recovery |
| Question marks for letters, before that | The full libraries look for fonts in the full system's folders | The fonts are there |
| **The window opened, 26 December, on the owner's Mac by 03:40, and every page was empty** | See below | |

![Safari's window with an empty page (test 0.0.23)](../pictures/15-safari-empty-page.png)

*Safari's window with an empty page, on the owner's Mac (test 0.0.23)*

**The empty pages came from the sound.** A VM without a sound device still starts macOS's sound server. With the full system's libraries it ended at every start, because recovery lacks its plug-ins. WebKit's process for graphics waits for it, and Safari ends that process after 3 s, and with it the page. Web Browser, with recovery's libraries, wasn't affected. **Cure:** no sound server in a VM without sound. In the session a page with text, canvas, WebGL and a video's controls then showed, 03:55.

![Safari's start page in the VM (session)](../pictures/16-safari-start-page.png)

*Safari's start page in the VM (session)*

![The test page: text, a form, canvas, WebGL and a video's controls (session)](../pictures/17-safari-shows-a-page.png)

*The test page: text, a form, canvas, WebGL and a video's controls (session)*

One thing we tried and took back: telling every program that this isn't recovery. The keeper of containers ended at once, and Calculator missed a bundle of private symbols.

## Menus with their own shape

![Calculator's menu in a black square (test 0.0.23)](../pictures/14-menu-in-a-black-square.png)

*Calculator's menu in a black square (test 0.0.23)*

A menu, a popover or a dialog was shown as the rectangle around it, with black or a piece of the window behind it. The guest now sends the shape of what it draws, corners and arrow included. Only menus and tooltips lie above everything; before, a dialog did too and covered other apps.

## Copy and paste

From 04:04, both ways: text, styled text, addresses and pictures. The Mac only says which kinds there are, and only while a window of the VM is in front. The guest asks for the content when something is pasted, so a program in the VM can't read along with what is copied on the Mac. What a password manager marks as secret isn't offered, and a remote session gets nothing. Each side was tested alone in the session.

## The whole screen

The guest's screen can take the place of the app windows, in a window or in full screen, switched while it runs. Its menu bar took a night. Recovery draws it with a program of its own, `MenuBarAgent`. Started with a job of its own it ran and made its window, and nothing showed. A small library inside it wrote down each call: it asks for its window to come to the front, and AppKit leaves that out, because of one bit in the window's style that says the window server will do it. In the VM the window server never does; why is open. A few lines make that one method say yes in that one program, and the bar shows, 05:05 on 26 December.

## What the owner found in 0.0.26

On 26 December, afternoon. Still wrong:

- The arrow keys stopped for a while in Terminal and came back; nobody knows what did it.
- **Full screen:** the app doesn't know that it is in full screen, a new tab leaves it, and other windows show pieces of the one in front.
- The guest's menu bar shows, but a click on it does nothing.
- Exposé and Cmd+\` bring a window to the front on the Mac only.
- One Dock icon stands for all of the VM's apps, and the start gives no sign until the first window. The owner asked for one icon for each app, and one that bounces while the VM starts.

The owner's report doesn't mention Safari's pages, the shape of menus or the clipboard, so those are proven in the session at most.

## App Store, iOS programs, Rosetta

A session for the night had these three on its list. It ended after 12 minutes, when the account's allowance was used up.

- **App Store:** doesn't open. It came from the Mac's macOS 26.7, the VM runs 27.3. The owner's rule since then: no mix of releases in one VM.
- **A small program of ours with iOS's UIKit**, in its form for the Mac, opens a window. A real iPhone app doesn't run yet.
- **Rosetta:** the first Intel program restarts the whole VM. The cause is open.

![Our UIKit program in the VM (session)](../pictures/18-uikit-program.png)

*Our UIKit program in the VM (session)*
