#pragma once
#include <IOSurface/IOSurfaceRef.h>

/* Shows each window of the guest as a window of this Mac. Takes over the main thread, for good; the VM runs on others.
 * VSOCK_DIR leads to the guest's agent, which starts HELPER, window/guest.m's program, once the guest's window server runs. */
void windows_run(const char *vsock_dir, const char *helper);
/* A new picture of the guest's whole screen, from any thread. SCALE: pixels for each point. */
void windows_frame(IOSurfaceRef screen, double scale);
