#pragma once
#include <stdbool.h>
#include <stdio.h>
#include <sys/types.h>

/* Experiments on this Mac for the holder of one SSH key: commands run as the user, but in a sandbox (lab.c has its rules) that may write to one folder, reads macOS's own files
 * and ours, and reaches no network but a few of Apple's servers (downloads, recovery and signing), through a proxy here. This side is outside of the sandbox and starts, watches and ends what runs in it. */
#define LAB_ASKS "it opens only if you say that these may be read: " /* and the kinds, at the end of a session's limits; its status is LAB_ASKED then */
#define LAB_ASKED 3
typedef struct {
    const char *folder;  /* the only place that may be written */
    const char *ours;    /* our files: may be read */
    const char *app;     /* the app with its helpers: may be read and run */
    const char *home, *server, *key;
    FILE *log;           /* each command and what this side does, for the user */
    long long most_bytes, keep_free; /* the folder's size and what stays free on the disk */
    long long most_memory;
    bool windows;        /* what runs in it may show windows. It then sees which windows other apps have, and where */
    const char *known;   /* kinds of this Mac's numbers and names, with commas, that the user has said may be read */
    void (*over)(const char *why);   /* a limit was passed: everything in the sandbox has ended already */
} lab;

int lab_open(const lab *l, int *port); /* the listening socket for the tunnel, or -1 */
void lab_close(void);
/* Tries what must not work, and what must. Prints a line for each and returns how many were wrong. */
int lab_limits(const lab *l);
/* If all of these BAD ones are numbers and names of this Mac: their kinds, with commas. */
const char *lab_only_names(int bad);
/* A second program of ours that waits for the first one's end, however it comes, and then ends everything in the sandbox with that mark. */
int lab_guard(const char *mark, const char *not_ours);
/* A program outside of the sandbox whose arguments and surroundings hold a secret, for the test. Ends with its standard input. */
int lab_canary(void);
