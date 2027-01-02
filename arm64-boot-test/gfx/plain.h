#pragma once
/* The pictures of screen.h (vmm/hv/src/modern), 60 times a second at most and only when the guest has drawn: each new one goes to FRAME as an IOSurface, the fullest of them to the file PICTURE. Either may be NULL. */
int plain_start(void (*frame)(void *surface), const char *picture);
void plain_finish(void);
unsigned long plain_frames(void);
