#pragma once
/*
 * Tells the guest's agent which files of a shared folder changed on the host, for a guest that never looks by itself.
 */
#include <stdint.h>

struct fuse_server;

/* path is the folder as the host's user gave it. */
struct share_watch *share_watch_new(const char *path);
/* As the never_looks of struct fuse_options, with the watch as its argument. Begins to watch, once. */
void share_watch_begin(void *watch, uint64_t top_inode);
/* Which server knows what the guest knows. Before the guest runs. */
void share_watch_serves(struct share_watch *watch, struct fuse_server *fs);
/* As the settle of struct fuse_options: returns once the guest knows of every change on the host until now, or after a while. */
void share_watch_settle(void *watch);
/* A change below the folder, or anywhere in it if path is NULL. Called by the host's file events, and by tests. */
void share_watch_changed(struct share_watch *watch, const char *path);
