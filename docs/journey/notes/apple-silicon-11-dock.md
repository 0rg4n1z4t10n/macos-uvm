# Standing in for the Dock

2026-12-25 and 26, boot tests 0.0.16 to 0.0.18.

**What we saw.** Terminal in its Mac window had no "New Window with Profile" in the menu of its Dock icon, and the yellow button was gray in every app.

**What we tried.** The menu of a Dock icon exists only in the app, which hands it to the Dock when asked. Recovery has no Dock. A small program in the guest took the
Dock's name, `com.apple.dock.server`, and printed what came. Each app says hello with a port of its own (message 96519). We asked that port as the Dock would (97005) and
got Terminal's whole menu within 1.2 ms, 82 KB with the profiles, in a format that starts with the word "alea" and names its entries in plain text. Sending an
entry's two numbers back (97014) opened a new window.

The yellow button took longer:

- AppKit turns it off when `NSRunningInBaseSystem()` says yes. That function asks a setting of the same name first, so one line of settings turns the button on.
  Terminal asks macOS itself and stays gray.
- With the button on, nothing happened. The app sends its wish to `com.apple.windowmanager.server`, the service behind Stage Manager, and waits for its word before it
  talks to the Dock. Recovery doesn't have that service either.
- The Dock's last message to an app says that the window has arrived (97003, with the window's number and a 1). Sent by us, without all that comes before, it was enough:
  the window left the screen, and the app counted it as minimized. Sent with a 0 it finishes the way back, which the app begins when the Dock says that the window
  was chosen (97000).

**What was wrong once more.** On the way back the window took 5 seconds. Our first guess was that we answered too soon, and a wait of 300 ms didn't help. The app's request
(96509) ends with a number that counts up, 1, 2, 3. The app waits for the answer with that number, and ours carried a 0. With the number the window is back within half a second.

**How it was proven.** In the remote session on a real Mac: all of Terminal's entries read with their profiles, "New Command…" opened its window, Disk Utility's and Terminal's windows went away and
came back, four times within half a second each once the number was right.

**What others knew.** Nothing that we found describes these messages. The numbers come from watching the apps and from the names of functions in Apple's libraries.
