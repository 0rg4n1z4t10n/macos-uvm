#pragma once

/* Shows each window of the guest as a window of this Mac. Takes over the main thread, for good; the VM runs on others.
 * VSOCK_DIR leads to the guest's agent, which starts HELPER, window/guest.m's program, once the guest's window server runs. */
/* RESIZE offers the guest another size of its screen, in pixels, while the whole of it shows; may be NULL. */
extern void (*windows_resize)(int width, int height);
void windows_run(const char *vsock_dir, const char *helper);
/* Right before the process ends. */
void windows_end(void);
/* A new picture of the guest's whole screen, an IOSurface, from any thread. */
void windows_frame(void *screen);
/* The guest's pointer as gfx_config's pointer has it, from any thread. */
void windows_pointer(void *image, int hot_x, int hot_y);
