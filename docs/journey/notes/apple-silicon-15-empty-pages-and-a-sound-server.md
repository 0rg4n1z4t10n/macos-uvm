# Empty pages and a sound server (26 December 2026)

Safari opened, took an address and showed nothing. Recovery's own Web Browser, with the same WebKit, showed pages. The page's text was there for the accessibility calls, so only the drawing was
missing. The log had WebKit's GPU process starting, and Safari ending it three seconds later, again and again.

A look at that process while it lived showed one thread asking macOS for the default sound device, and waiting. `coreaudiod`, the sound server, was starting, crashing and starting again. With the
full system's libraries it wants a plug-in (`AudioDSP.component`) that recovery doesn't carry, and it uses the empty answer as if it were an object. With recovery's own libraries it never asks.

The virtual machine has no sound card, so the server now goes before Safari starts, with one `launchctl bootout`. WebKit hears that there is no sound and carries on: text, canvas, WebGL and form
fields all show.

Dead ends: the GPU process's sandbox, its access to the graphics card, and the look's files. All were fine.

What this leaves: sound needs a sound card in the virtual machine and that plug-in in a layer.
