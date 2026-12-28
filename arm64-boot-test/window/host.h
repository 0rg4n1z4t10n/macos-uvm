#pragma once
#import <Foundation/Foundation.h>

/* Shows each window of the guest as a window of this Mac. Takes over the main thread, for good; the VM runs on others.
 * VSOCK_DIR leads to the guest's agent, which starts HELPER, window/guest.m's program with its words separated by spaces, once the guest's window server runs. */
/* RESIZE offers the guest another size of its screen, in pixels, while the whole of it shows; may be NULL. */
extern void (*windows_resize)(int width, int height);
/* Runs once, when the guest's window server is there and our program stands in for its Dock, so that apps can start. On the main thread. */
extern void (*windows_ready)(void);
/* Whether this process may talk to the Mac's window server. */
bool windows_possible(void);
void windows_run(const char *vsock_dir, const char *helper);
/* For each further app of the guest this program starts once more as "uvm-start --app SOCKET STARTER", which calls windows_for_app. FOLDER gives the path of a copy inside an app folder
 * of that name; NULL keeps all apps in one program. */
extern NSString *(*windows_folder)(NSString *name);
/* The first app and the whole screen get a program of their own too, and this one has no place in the Dock. */
extern bool windows_apart;
/* Hears of what can be seen on the Mac, and when, in milliseconds since 1970. On the main thread. PICTURE marks the first real picture of a window of an app. */
extern void (*windows_said)(double at, const char *text, bool picture);
/* With windows_apart: the socket of the program for the first app, which was started before this one; may be NULL. */
extern const char *windows_first;
/* The program for one app. It bounces in the Dock, as macOS has it for a program that is starting, until its first window is there. It ends when STARTER does before SOCKET is there. */
int windows_for_app(const char *socket, pid_t starter);
/* Pictures of the VM's windows as this program shows them, made from its own layers and not from the screen, into shown-N.png of the current folder, and what happened to them into
 * shown.txt. DONE runs on the main thread. From any thread. */
#define SHOWN_MOST 16
void windows_shown(void (^done)(void));
/* Right before the process ends. */
void windows_end(void);
/* A new picture of the guest's whole screen, an IOSurface, from any thread. */
void windows_frame(void *screen);
/* The guest's pointer as gfx_config's pointer has it, from any thread. */
void windows_pointer(void *image, int hot_x, int hot_y);
