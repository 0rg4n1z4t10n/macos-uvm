#pragma once
/*
 * Serves one folder of the host with the FUSE protocol. What carries the requests is pci_virtio_fs.c's business.
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/uio.h>

struct fuse_server;

struct fuse_options {
	bool readonly;
	bool trace;		/* each request on stderr */
	uint32_t uid, gid;	/* who owns the host user's files in the guest */
	unsigned cache_ms;	/* how long the guest may go without asking again */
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
/* For tests: files the guest has open, and files and folders it knows besides the shared folder itself. */
void fuse_server_count(struct fuse_server *fs, unsigned *handles, unsigned *nodes);
