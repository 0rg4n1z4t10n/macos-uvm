# Three faults with causes elsewhere

2026-12-26, boot tests 0.0.16 to 0.0.19, found in the remote session on a real Mac.

**Calculator had no window.** It opened in the guest, and the Mac showed nothing. The log said "it watches the guest's windows" 404 times. We suspected the library cache, which is
the large one for Calculator, and waited longer for the app. That wasn't it. The program that sends the windows also sends the app's icon as one line of text. Calculator's
line has 67,300 characters, and the Mac's side took at most 65,535 in one message and started over. The icon now goes in pieces.

**Web Browser was "not connected".** First the name of the site couldn't be found: WebKit asks Apple's own name service, which we had replaced. With that service running, the page
said "You Are Not Connected to the Internet". Our program sets the network card up before launchd runs, address and route. Later `configd` starts and throws away the
route it finds. Network.framework then says "unsatisfied, no network route". We showed it by ending `configd` in a VM with a made-up card: the route was gone two seconds
later. The script that tells `configd` about the network took the router from that route, so it had none to tell. It now works out both, and `configd` sets the route itself.

**A question came as a window that was too large.** RepairAssistant's "Are you sure you want to exit" showed a cut-out of the window behind it, and that window had a brighter patch in
the same place. A sheet's window has a wide see-through edge for its shadow. The Mac's picture of it is taken from the guest's screen, so the edge showed what lies behind.
The patch was the part of the window behind as it was before the question dimmed it. A sheet now stays in the picture of its window. macOS hangs a sheet on an invisible window
and that one on the visible one, so the program follows two steps up.

**A fourth is open.** With the large library cache all interface text is question marks: "XTFontStaticRegistry data for BaseSystem is not available". Recovery's libraries hold a list of
recovery's fonts, the large ones don't.
