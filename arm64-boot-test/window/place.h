#pragma once

/* Where the pointer is in the guest. FRAME is the window's place on the Mac, counted from the bottom as AppKit does, and GUEST the same window's
 * place in the guest, counted from the top. The places may differ: macOS keeps windows below its menu bar. The sizes differ only for a moment, on the way to full screen. */
static inline CGPoint place_in_guest(CGPoint mouse, CGRect frame, CGRect guest) {
    double across = frame.size.width > 0 ? guest.size.width / frame.size.width : 1, down = frame.size.height > 0 ? guest.size.height / frame.size.height : 1;
    return CGPointMake(guest.origin.x + (mouse.x - frame.origin.x) * across, guest.origin.y + (frame.origin.y + frame.size.height - mouse.y) * down);
}

/* A rectangle of that size in the middle of B, on whole points, and not larger than B. */
static inline CGRect centered(CGRect b, CGSize s) {
    double w = s.width < b.size.width ? s.width : b.size.width, h = s.height < b.size.height ? s.height : b.size.height;
    return CGRectMake(floor(b.origin.x + (b.size.width - w) / 2), floor(b.origin.y + (b.size.height - h) / 2), w, h);
}

/* A window with the shadow that macOS draws around it, somewhat larger than it can be seen. */
static inline CGRect with_shadow(CGRect r) { return CGRectMake(r.origin.x - 48, r.origin.y - 30, r.size.width + 96, r.size.height + 100); }
