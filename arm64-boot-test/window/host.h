#pragma once
#import <Foundation/Foundation.h>

/* Shows each window of the guest as a window of this Mac. Takes over the main thread, for good; the VM runs on others.
 * VSOCK_DIR leads to the guest's agent, which starts HELPER, window/guest.m's program, once the guest's window server runs. */
/* RESIZE offers the guest another size of its screen, in pixels, while the whole of it shows; may be NULL. */
extern void (*windows_resize)(int width, int height);
void windows_run(const char *vsock_dir, const char *helper);
/* For each further app of the guest this program starts once more as "uvm-start --app NUMBER NAME", which calls windows_for_app. FOLDER gives the path of a copy inside an app folder
 * of that name; NULL keeps all apps in one program. */
extern NSString *(*windows_folder)(NSString *name);
int windows_for_app(int app);
/* Pictures of the VM's windows as this program shows them, made from its own layers and not from the screen, into shown-N.png of the current folder, and what happened to them into
 * shown.txt. DONE runs on the main thread. From any thread. */
#define SHOWN_MOST 8
void windows_shown(void (^done)(void));
/* Right before the process ends. */
void windows_end(void);
/* A new picture of the guest's whole screen, an IOSurface, from any thread. */
void windows_frame(void *screen);
/* The guest's pointer as gfx_config's pointer has it, from any thread. */
void windows_pointer(void *image, int hot_x, int hot_y);
