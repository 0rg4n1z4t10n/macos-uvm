#pragma once
/*
 * Serves one folder of the host with the FUSE protocol. What carries the requests is pci_virtio_fs.c's business.
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/uio.h>

struct fuse_server;

/* A name that our agent looks for in the guest, see docs/spec/agent-protocol.md. Any number follows, since macOS remembers that a
 * name led nowhere. */
#define FUSE_SETTLE_NAME ".uvm-settle:"

struct fuse_options {
	bool readonly;
	bool trace;		/* each request on stderr */
	uint32_t uid, gid;	/* who owns the host user's files in the guest */
	unsigned cache_ms;	/* how long the guest may go without asking again */
	unsigned hold_ms;	/* the same for the size and times of a file, if the guest never looks and so has to be told of changes */
	/* Called when a guest introduces itself that keeps names and contents without ever checking them, as macOS does. */
	void (*never_looks)(void *arg, uint64_t top_inode);
	/* Called when the guest asks for the file system's size (statfs) after it looked for the name FUSE_SETTLE_NAME in the folder,
	 * which our agent does before it runs a command. A lookup itself must not wait: it locks the folder in the guest. */
	void (*settle)(void *arg);
	void *arg;
};

/* One for each thread that serves requests. */
struct fuse_scratch {
	_Alignas(8) uint8_t in[128 * 1024 + 4096];
	_Alignas(8) uint8_t out[128 * 1024 + 4096];
};

/* NULL with errno set if the folder can't be opened. */
struct fuse_server *fuse_server_open(const char *path, const struct fuse_options *options);
/*
 * Serves one request and returns how many bytes of out are the reply, 0 for a request that has none. Any number of threads
 * may call it. The lengths in both iovecs are changed.
 */
size_t fuse_server_request(struct fuse_server *fs, struct fuse_scratch *scratch, struct iovec *in, int nin,
	struct iovec *out, int nout);
/* Forgets what the guest had open. No request may be under way. */
void fuse_server_reset(struct fuse_server *fs);
/*
 * After a change on the host: what a guest that never looks should forget of a path, which is relative to the folder. A file
 * that it doesn't have open gets a new number once its name is looked up again, and so new contents, too. From now on the server
 * says of what this name led to that it's gone, until then. WAIT is raised to the ms for which the guest won't ask about it yet.
 */
enum fuse_stale { FUSE_STALE_NOTHING, FUSE_STALE_NAME, FUSE_STALE_CONTENTS };
enum fuse_stale fuse_server_stale(struct fuse_server *fs, const char *path, unsigned *wait);
/*
 * Closes files that the host has replaced, those whose names were looked up again before the last call: until then a program in
 * the guest may still be on its way from the name to the file. Says whether there are others.
 */
bool fuse_server_let_go(struct fuse_server *fs);
/* Calls tell() with what the guest knows by this path, or by one that a Mac's disk takes for the same: "Foo.h" is "foo.h" there. */
void fuse_server_alike(struct fuse_server *fs, const char *path, void (*tell)(void *arg, const char *path), void *arg);
/* Calls tell() with the path of everything the guest knows. */
void fuse_server_known(struct fuse_server *fs, void (*tell)(void *arg, const char *path), void *arg);
/* For tests: files the guest has open, and files and folders it knows besides the shared folder itself. */
void fuse_server_count(struct fuse_server *fs, unsigned *handles, unsigned *nodes);
