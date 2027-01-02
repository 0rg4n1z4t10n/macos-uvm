/*-
 * Copyright (c) 2013  Peter Grehan <grehan@freebsd.org>
 * Copyright (c) 2015 xhyve developers
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 * $FreeBSD$
 */

#include <sys/param.h>
#include <sys/queue.h>
#include <sys/errno.h>
#include <sys/stat.h>
#include <sys/ioctl.h>
#ifdef __APPLE__
#if __has_include(<sys/disk.h>) /* zig's headers, for the build on Linux, don't have it */
#include <sys/disk.h>
#endif
#include <sys/mount.h>
#else /* Apple silicon's devices are tested on Linux */
#include <sys/vfs.h>
#endif

#include <assert.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <stdbool.h>
#include <time.h>
#include <unistd.h>

#include <xhyve/xhyve.h>
#include <xhyve/block_if.h>
#include <xhyve/block_cow.h>
#include <xhyve/block_map.h>
#include <xhyve/dtrace.h>
#include <xhyve/first_write.h>
#include <xhyve/support/misc.h>
#include <xhyve/uvm_target.h>

#include "mirage_block_c.h"

#define BLOCKIF_SIG	0xb109b109

#ifndef OFF_MAX /* Linux */
#define OFF_MAX INT64_MAX
#endif
#ifndef MAXPHYS
#define MAXPHYS (1024 * 1024)
#endif

#ifndef ALIGNUP
#define ALIGNUP(x, a) (((x - 1) & ~(a - 1)) + a)
#endif

#ifndef ALIGNDOWN
#define ALIGNDOWN(x, a) (-(a) & (x))
#endif

/* Each target's threads per disk and longest queue (uvm_target.h). */
#define BLOCKIF_NUMTHR	UVM_DISK_THREADS
#define BLOCKIF_MAXREQ	(UVM_DISK_QUEUE + BLOCKIF_NUMTHR)

enum blockop {
	BOP_READ,
	BOP_WRITE,
	BOP_FLUSH,
	BOP_DELETE
};

enum blockstat {
	BST_FREE,
	BST_BLOCK,
	BST_PEND,
	BST_BUSY,
	BST_DONE
};

struct blockif_elem {
	TAILQ_ENTRY(blockif_elem) be_link;
	struct blockif_req  *be_req;
	enum blockop	     be_op;
	enum blockstat	     be_status;
	pthread_t            be_tid;
	off_t		     be_block;
};

struct blockif_ctxt {
	int			bc_magic;
	char			ident[16];
	int			bc_fd;
	struct block_map	*bc_map;	/* the disk is a map of host files */
	struct block_cow	*bc_cow;	/* writes go to another file */
	pthread_mutex_t		bc_cow_mtx;	/* which is for one thread at a time */
#ifdef HAVE_OCAML_QCOW
	mirage_block_handle	bc_mbh;
#endif
	int			bc_ischr;
	int			bc_isgeom;
	int			bc_candelete;
	int			bc_rdonly;
	ssize_t			bc_read_now;	/* reads up to this size needn't go to the thread */
	off_t			bc_size;
	int			bc_sectsz;
	int			bc_psectsz;
	size_t			bc_delete_alignment; /* f_bsize always a power of 2 */
	void*       		bc_delete_zero_buf;
	int			bc_psectoff;
	int			bc_closing;
	pthread_t		bc_btid[BLOCKIF_NUMTHR];
        pthread_mutex_t		bc_mtx;
        pthread_cond_t		bc_cond;
	pthread_cond_t		bc_done;	/* a request got BST_DONE */

	/* Request elements and free/pending/busy queues */
	TAILQ_HEAD(, blockif_elem) bc_freeq;
	TAILQ_HEAD(, blockif_elem) bc_pendq;
	TAILQ_HEAD(, blockif_elem) bc_busyq;
	struct blockif_elem	bc_reqs[BLOCKIF_MAXREQ];
};

static inline size_t iovec_len(const struct iovec *iov, int iovcnt)
{
	size_t len = 0;
	int i;

	for (i = 0; i < iovcnt; i++)
		len += iov[i].iov_len;

	return (len);
}


static ssize_t
block_preadv(struct blockif_ctxt *bc, const struct iovec *iov, int iovcnt,
	     off_t offset)
{
	ssize_t ret;

	if (HYPERKIT_BLOCK_PREADV_ENABLED())
		HYPERKIT_BLOCK_PREADV(offset, iovec_len(iov, iovcnt));

	if (bc->bc_cow != NULL) {
		pthread_mutex_lock(&bc->bc_cow_mtx);
		ret = block_cow_preadv(bc->bc_cow, iov, iovcnt, offset);
		pthread_mutex_unlock(&bc->bc_cow_mtx);
	} else if (bc->bc_map != NULL)
		ret = block_map_preadv(bc->bc_map, iov, iovcnt, offset);
	else if (bc->bc_fd >= 0)
		ret = preadv(bc->bc_fd, iov, iovcnt, offset);

#ifdef HAVE_OCAML_QCOW
	else if (bc->bc_mbh >= 0)
		ret = mirage_block_preadv(bc->bc_mbh, iov, iovcnt, offset);
#endif
	else
		abort();

	HYPERKIT_BLOCK_PREADV_DONE(offset, ret);
	return (ret);
}


static ssize_t
block_pwritev(struct blockif_ctxt *bc, const struct iovec *iov, int iovcnt,
	      off_t offset)
{
	ssize_t ret;

	if (HYPERKIT_BLOCK_PWRITEV_ENABLED())
		HYPERKIT_BLOCK_PWRITEV(offset, iovec_len(iov, iovcnt));

	if (bc->bc_cow != NULL) {
		pthread_mutex_lock(&bc->bc_cow_mtx);
		ret = block_cow_pwritev(bc->bc_cow, iov, iovcnt, offset);
		pthread_mutex_unlock(&bc->bc_cow_mtx);
	} else if (bc->bc_fd >= 0)
		ret = pwritev(bc->bc_fd, iov, iovcnt, offset);

#ifdef HAVE_OCAML_QCOW
	else if (bc->bc_mbh >= 0)
		ret = mirage_block_pwritev(bc->bc_mbh, iov, iovcnt, offset);
#endif
	else
		abort();

	HYPERKIT_BLOCK_PWRITEV_DONE(offset, ret);
	return (ret);
}

static int
block_delete(struct blockif_ctxt *bc, off_t offset, off_t len)
{
	int ret = -1;

#ifdef __FreeBSD__
	off_t arg[2] = { offset, len };
#endif
	if (HYPERKIT_BLOCK_DELETE_ENABLED())
		HYPERKIT_BLOCK_DELETE(offset, len);

	if (!bc->bc_candelete)
		errno = EOPNOTSUPP;
	else if (bc->bc_rdonly)
		errno = EROFS;
#ifdef HAVE_OCAML_QCOW
	if (bc->bc_mbh >= 0) {
		ret = mirage_block_delete(bc->bc_mbh, offset, len);
		goto out;
	}
#endif
#ifdef __FreeBSD__
	if ((bc->bc_fd >= 0) && (bc->bc_ischr)) {
		ret = ioctl(bc->bc_fd, DIOCGDELETE, arg);
		errno = EOPNOTSUPP;
		goto out;
	}
#elif __APPLE__
	if (bc->bc_fd >= 0) {
		/* PUNCHHOLE lengths and offsets have to be aligned so explicitly write zeroes
		   into the unaligned parts at the beginning and the end. This wouldn't be necessary
		   if the host and guest had the same sector size */
		assert (offset >= 0);
		assert (len >= 0);
		size_t fp_offset = (size_t) offset;
		size_t fp_length = (size_t) len;

		size_t aligned_offset = ALIGNUP(fp_offset, bc->bc_delete_alignment);
		if (aligned_offset != fp_offset) {
			size_t len_to_zero = MIN(fp_length, aligned_offset - fp_offset);
			assert(len_to_zero < bc->bc_delete_alignment);
			ssize_t written = pwrite(bc->bc_fd, bc->bc_delete_zero_buf,
				len_to_zero, (off_t)fp_offset);
			if (written == -1) goto out;
			fp_offset += len_to_zero;
			fp_length -= len_to_zero;
		}
		size_t aligned_length = ALIGNDOWN(fp_length, bc->bc_delete_alignment);
		if (aligned_length >= bc->bc_delete_alignment) {
			assert(fp_offset % bc->bc_delete_alignment == 0);
			struct fpunchhole arg = {
				.fp_flags = 0,
				.reserved = 0,
				.fp_offset = (off_t)fp_offset,
				.fp_length = (off_t)aligned_length
			};
			int punched = fcntl(bc->bc_fd, F_PUNCHHOLE, &arg);
			if (punched == -1) goto out;
			fp_offset += aligned_length;
			fp_length -= aligned_length;
		}
		if (fp_length > 0) {
			assert(fp_length < bc->bc_delete_alignment);
			assert(fp_offset % bc->bc_delete_alignment == 0);
			ssize_t written = pwrite(bc->bc_fd, bc->bc_delete_zero_buf,
				fp_length, (off_t)fp_offset);
			if (written == -1) goto out;
		}
		ret = 0;
	}
#else
	errno = EOPNOTSUPP;
#endif
#if defined(__APPLE__) || defined(__FreeBSD__)
out:
#endif
	HYPERKIT_BLOCK_DELETE_DONE(offset, ret);
	return ret;
}

static int
block_flush(struct blockif_ctxt *bc)
{
	if (bc->bc_cow != NULL) {
		pthread_mutex_lock(&bc->bc_cow_mtx);
		int err = block_cow_flush(bc->bc_cow);

		pthread_mutex_unlock(&bc->bc_cow_mtx);
		return (err);
	}
	if (bc->bc_map != NULL)
		return (0);
	if (bc->bc_fd >= 0) {
#ifdef DKIOCSYNCHRONIZECACHE
		if (bc->bc_ischr) {
			if (ioctl(bc->bc_fd, DKIOCSYNCHRONIZECACHE))
				return (errno);
		} else
#endif
		if (fsync(bc->bc_fd))
			return (errno);
		return (0);

#ifdef HAVE_OCAML_QCOW
	} else if (bc->bc_mbh >= 0) {
		if (mirage_block_flush(bc->bc_mbh))
			return (errno);
		return (0);
#endif
	} else
		abort();
}


static pthread_mutex_t blockif_all_mtx = PTHREAD_MUTEX_INITIALIZER;
static struct blockif_ctxt *blockif_all[64];

static void
blockif_listed(struct blockif_ctxt *bc, bool on)
{
	pthread_mutex_lock(&blockif_all_mtx);
	for (size_t i = 0; i < sizeof(blockif_all) / sizeof(blockif_all[0]); i++)
		if (on ? blockif_all[i] == NULL : blockif_all[i] == bc) {
			blockif_all[i] = on ? bc : NULL;
			break;
		}
	pthread_mutex_unlock(&blockif_all_mtx);
}

/* Waits up to MS for every disk's requests to end, then flushes its file, so that the files of a paused VM can be copied. Nonzero if one didn't. */
int
blockif_quiesce_all(int ms)
{
	struct timespec until;
	int busy = 0;

	clock_gettime(CLOCK_REALTIME, &until);
	until.tv_sec += ms / 1000;
	until.tv_nsec += (long)(ms % 1000) * 1000000L;
	if (until.tv_nsec >= 1000000000L) {
		until.tv_sec++;
		until.tv_nsec -= 1000000000L;
	}
	pthread_mutex_lock(&blockif_all_mtx);
	for (size_t i = 0; i < sizeof(blockif_all) / sizeof(blockif_all[0]); i++) {
		struct blockif_ctxt *bc = blockif_all[i];

		if (bc == NULL)
			continue;
		pthread_mutex_lock(&bc->bc_mtx);
		while (!TAILQ_EMPTY(&bc->bc_pendq) || !TAILQ_EMPTY(&bc->bc_busyq))
			if (pthread_cond_timedwait(&bc->bc_done, &bc->bc_mtx, &until) == ETIMEDOUT)
				break;
		busy |= !TAILQ_EMPTY(&bc->bc_pendq) || !TAILQ_EMPTY(&bc->bc_busyq);
		pthread_mutex_unlock(&bc->bc_mtx);
		if (!bc->bc_rdonly)
			busy |= block_flush(bc) != 0;
	}
	pthread_mutex_unlock(&blockif_all_mtx);
	return (busy);
}

static int
block_close(struct blockif_ctxt *bc)
{
	if (bc->bc_cow != NULL)
		block_cow_close(bc->bc_cow);
	if (bc->bc_map != NULL)
		block_map_close(bc->bc_map);
	if (bc->bc_fd >= 0)
		return (close(bc->bc_fd));
#ifdef HAVE_OCAML_QCOW
	if (bc->bc_mbh >= 0)
		return (mirage_block_close(bc->bc_mbh));
#endif
	abort();
}


static int
blockif_enqueue(struct blockif_ctxt *bc, struct blockif_req *breq,
		enum blockop op)
{
	struct blockif_elem *be, *tbe;
	off_t off;
	int i;

	be = TAILQ_FIRST(&bc->bc_freeq);
	assert(be != NULL);
	assert(be->be_status == BST_FREE);
	TAILQ_REMOVE(&bc->bc_freeq, be, be_link);
	be->be_req = breq;
	be->be_op = op;
	switch (op) {
	case BOP_READ:
	case BOP_WRITE:
	case BOP_DELETE:
		off = breq->br_offset;
		for (i = 0; i < breq->br_iovcnt; i++)
			off += breq->br_iov[i].iov_len;
		break;
	case BOP_FLUSH:
		off = OFF_MAX;
	}
	be->be_block = off;
	TAILQ_FOREACH(tbe, &bc->bc_pendq, be_link) {
		if (tbe->be_block == breq->br_offset)
			break;
	}
	if (tbe == NULL) {
		TAILQ_FOREACH(tbe, &bc->bc_busyq, be_link) {
			if (tbe->be_block == breq->br_offset)
				break;
		}
	}
	/* With several threads, a request needn't wait for the one that ends where it begins. */
	if (tbe == NULL || BLOCKIF_NUMTHR > 1)
		be->be_status = BST_PEND;
	else
		be->be_status = BST_BLOCK;
	TAILQ_INSERT_TAIL(&bc->bc_pendq, be, be_link);
	return (be->be_status == BST_PEND);
}

static int
blockif_dequeue(struct blockif_ctxt *bc, pthread_t t, struct blockif_elem **bep)
{
	struct blockif_elem *be;

	TAILQ_FOREACH(be, &bc->bc_pendq, be_link) {
		if (be->be_status == BST_PEND)
			break;
		assert(be->be_status == BST_BLOCK);
	}
	if (be == NULL)
		return (0);
	TAILQ_REMOVE(&bc->bc_pendq, be, be_link);
	be->be_status = BST_BUSY;
	be->be_tid = t;
	TAILQ_INSERT_TAIL(&bc->bc_busyq, be, be_link);
	*bep = be;
	return (1);
}

static void
blockif_complete(struct blockif_ctxt *bc, struct blockif_elem *be)
{
	struct blockif_elem *tbe;

	if (be->be_status == BST_DONE || be->be_status == BST_BUSY)
		TAILQ_REMOVE(&bc->bc_busyq, be, be_link);
	else
		TAILQ_REMOVE(&bc->bc_pendq, be, be_link);
	TAILQ_FOREACH(tbe, &bc->bc_pendq, be_link) {
		if (tbe->be_req->br_offset == be->be_block)
			tbe->be_status = BST_PEND;
	}
	be->be_tid = 0;
	be->be_status = BST_FREE;
	be->be_req = NULL;
	TAILQ_INSERT_TAIL(&bc->bc_freeq, be, be_link);
}

static void
blockif_proc(struct blockif_ctxt *bc, struct blockif_elem *be, uint8_t *buf)
{
	struct blockif_req *br;
	ssize_t clen, len, off, boff, voff;
	int i, err;

	br = be->be_req;
	if (br->br_iovcnt <= 1)
		buf = NULL;
	err = 0;
	if (be->be_op != BOP_FLUSH && (br->br_offset < 0 || br->br_resid < 0 ||
	    br->br_offset > bc->bc_size ||
	    br->br_resid > bc->bc_size - br->br_offset))
		err = EINVAL;
	else switch (be->be_op) {
	case BOP_READ:
		if (buf == NULL) {
			if ((len = block_preadv(bc, br->br_iov, br->br_iovcnt,
			           br->br_offset)) < 0)
				err = errno;
			else if ((br->br_resid -= len) != 0)
				err = EIO;
			break;
		}
		i = 0;
		off = voff = 0;
		while (br->br_resid > 0) {
			len = MIN(br->br_resid, MAXPHYS);
			struct iovec iov;
			iov.iov_base = buf;
			iov.iov_len = (size_t)len;
			if (block_preadv(bc, &iov, 1,
					 br->br_offset + off) < 0) {
				err = errno;
				break;
			}
			boff = 0;
			do {
				clen = MIN(len - boff,
				    (ssize_t)br->br_iov[i].iov_len - voff);
				memcpy((char *)br->br_iov[i].iov_base + voff,
				    buf + boff, clen);
				if (clen < (ssize_t)br->br_iov[i].iov_len - voff)
					voff += clen;
				else {
					i++;
					voff = 0;
				}
				boff += clen;
			} while (boff < len);
			off += len;
			br->br_resid -= len;
		}
		break;
	case BOP_WRITE:
		if (bc->bc_rdonly) {
			err = EROFS;
			break;
		}
		if (buf == NULL) {
			if ((len = block_pwritev(bc, br->br_iov, br->br_iovcnt,
			           br->br_offset)) < 0)
				err = errno;
			else if ((br->br_resid -= len) != 0)
				err = EIO;
			break;
		}
		i = 0;
		off = voff = 0;
		while (br->br_resid > 0) {
			len = MIN(br->br_resid, MAXPHYS);
			boff = 0;
			do {
				clen = MIN(len - boff,
				    (ssize_t)br->br_iov[i].iov_len - voff);
				memcpy(buf + boff,
				    (char *)br->br_iov[i].iov_base + voff,
				    clen);
				if (clen <
				    (ssize_t)br->br_iov[i].iov_len - voff)
					voff += clen;
				else {
					i++;
					voff = 0;
				}
				boff += clen;
			} while (boff < len);
			struct iovec iov;
			iov.iov_base = buf;
			iov.iov_len = (size_t)len;
			if (block_pwritev(bc, &iov, 1, br->br_offset +
			    off) < 0) {
				err = errno;
				break;
			}
			off += len;
			br->br_resid -= len;
		}
		break;
	case BOP_FLUSH:
		err = block_flush(bc);
		break;
	case BOP_DELETE:
		if (block_delete(bc, br->br_offset, br->br_resid) < 0) {
			err = errno;
			break;
		}
		br->br_resid = 0;
		break;
	}

	if (be->be_op == BOP_READ)
		for (i = 0; i < br->br_iovcnt; i++)
			uvm_host_written(br->br_iov[i].iov_base, br->br_iov[i].iov_len);

	pthread_mutex_lock(&bc->bc_mtx);
	be->be_status = BST_DONE;
	pthread_cond_broadcast(&bc->bc_done);
	pthread_mutex_unlock(&bc->bc_mtx);

	(*br->br_callback)(br, err);
}

static void *
blockif_thr(void *arg)
{
	struct blockif_ctxt *bc;
	struct blockif_elem *be;
	pthread_t t;
	uint8_t *buf;

#ifdef HAVE_OCAML_QCOW
	mirage_block_register_thread();
#endif

	bc = arg;
	if (bc->bc_isgeom)
		buf = malloc(MAXPHYS);
	else
		buf = NULL;
	t = pthread_self();

#ifdef __APPLE__
	pthread_setname_np(bc->ident);
#endif
	uvm_device_thread();

	pthread_mutex_lock(&bc->bc_mtx);
	for (;;) {
		while (blockif_dequeue(bc, t, &be)) {
			pthread_mutex_unlock(&bc->bc_mtx);
			blockif_proc(bc, be, buf);
			pthread_mutex_lock(&bc->bc_mtx);
			blockif_complete(bc, be);
			pthread_cond_broadcast(&bc->bc_done);
		}
		/* Check ctxt status here to see if exit requested */
		if (bc->bc_closing)
			break;
		pthread_cond_wait(&bc->bc_cond, &bc->bc_mtx);
	}
	pthread_mutex_unlock(&bc->bc_mtx);

	if (buf)
		free(buf);
	pthread_exit(NULL);
	return (NULL);
}

static ssize_t
read_map(void *map, const struct iovec *iov, int iovcnt, off_t offset)
{
	return (block_map_preadv(map, iov, iovcnt, offset));
}

static ssize_t
read_file(void *fd, const struct iovec *iov, int iovcnt, off_t offset)
{
	return (preadv((int)(intptr_t)fd, iov, iovcnt, offset));
}

struct blockif_ctxt *
blockif_open(const char *optstr, const char *ident, int ro)
{
	char *copy, *rest, *parts[8];
	struct blockif_ctxt *bc;
	int n = 0;

	rest = copy = strdup(optstr);
	while (rest != NULL && n < 8)
		parts[n++] = strsep(&rest, ",");
	bc = copy != NULL && rest == NULL ? blockif_open_parts(parts, n, ident, ro) : NULL;
	free(copy);
	return (bc);
}

struct blockif_ctxt *
blockif_open_parts(char *const *parts, int nparts, const char *ident, int ro)
{
	// char name[MAXPATHLEN];
	char *nopt, *cp;
	struct blockif_ctxt *bc;
	struct stat sbuf;
	struct statfs fsbuf;
	// struct diocgattr_arg arg;
	off_t size, psectsz, psectoff, blocks UNUSED;
	int extra, fd, i, sectsz;
	size_t delete_alignment;
	void *delete_zero_buf;
	struct block_map *map = NULL;
	int bad_map;
	struct block_cow *cow = NULL;
	char *writes = NULL;
	int nocache, sync, candelete, geom, ssopt, pssopt;
	mirage_block_handle mbh UNUSED;
	int use_mirage = 0;

#ifdef HAVE_OCAML_QCOW
	char *mirage_qcow_config = NULL;
	char *mirage_qcow_stats_config = NULL;
	struct mirage_block_stat msbuf;
#endif

	fd = -1;
	mbh = -1;
	ssopt = 0;
	nocache = 0;
	sync = 0;

	pssopt = 0;

	/*
	 * The first element in the optstring is always a pathname.
	 * Optional elements follow
	 */
	nopt = parts[0];
	for (i = 1; i < nparts; i++) {
		cp = parts[i];
		if (!strcmp(cp, "nocache"))
			nocache = 1;
		else if (!strcmp(cp, "sync") || !strcmp(cp, "direct"))
			sync = 1;
		else if (!strcmp(cp, "ro"))
			ro = 1;
		else if (!strncmp(cp, "writes=", 7))
			writes = cp + 7;
#ifdef HAVE_OCAML_QCOW
		else if (!strcmp(cp, "format=qcow"))
			use_mirage = 1;
		else if (strncmp(cp, "qcow-config=", 12) == 0)
			mirage_qcow_config = cp + 12;
		else if (strncmp(cp, "qcow-stats-config=", 18) == 0)
			mirage_qcow_stats_config = cp + 18;
#endif
		else if (sscanf(cp, "sectorsize=%d/%d", &ssopt, &pssopt) == 2)
			;
		else if (sscanf(cp, "sectorsize=%d", &ssopt) == 1)
			pssopt = ssopt;
		else {
			fprintf(stderr, "Invalid device option \"%s\"\n", cp);
			goto err;
		}
	}

	extra = 0;
	if (nocache) {
		perror("xhyve: nocache support unimplemented");
		goto err;
		// extra |= O_DIRECT;
	}
	if (sync)
		extra |= O_SYNC;

	candelete = 0;
	sectsz = DEV_BSIZE;
	delete_alignment = DEV_BSIZE;

	if (use_mirage) {
#ifdef HAVE_OCAML_QCOW
		mirage_block_register_thread();
		mbh = mirage_block_open(nopt, mirage_qcow_config, mirage_qcow_stats_config);
		if (mbh < 0) {
			perror("Could not open mirage-block device");
			goto err;
		}
		if (mirage_block_stat(mbh, &sbuf, &msbuf) < 0) {
			perror("Could not stat backing file");
			goto err;
		}
		candelete = msbuf.candelete;
#else
		abort();
#endif
	} else {
		/* Before the lock, so that several VMs can share a map. */
		if (block_map_is(nopt) || writes != NULL)
			ro = 1;
		fd = open(nopt, (ro ? O_RDONLY : O_RDWR) | extra);
		if ((fd < 0) && !ro) {
			/* Attempt a r/w fail with a r/o open */
			fd = open(nopt, O_RDONLY | extra);
			ro = 1;
		}

		if (fd < 0) {
			perror("Could not open backing file");
			goto err;
		}
		/* Lock the file to prevent concurrent write+write or read+write as this
		   would usually lead to corruption */
		if (block_lock(nopt, fd, ro ? LOCK_SH : LOCK_EX) < 0) {
			perror("Could not lock backing file");
			goto err;
		}
		if (fstat(fd, &sbuf) < 0) {
			perror("Could not stat backing file");
			goto err;
		}
		if (fstatfs(fd, &fsbuf) < 0) {
			perror("Could not stat backfile file filesystem");
			goto err;
		}
		delete_alignment = (size_t)fsbuf.f_bsize;
		if (delete_alignment & (delete_alignment - 1))
			delete_alignment = 4096;
#ifdef __APPLE__
		if (!ro) {
			/* Check to see whether we can use F_PUNCHHOLE on this file */
			struct fpunchhole arg = { .fp_flags = 0, .reserved = 0, .fp_offset = 0, .fp_length = 0 };
			if (fcntl(fd, F_PUNCHHOLE, &arg) == 0) {
				/* Sparse files are supported: enable TRIM */
				candelete = 1;
			} else {
				fprintf(stderr, "%s: fcntl(F_PUNCHHOLE) %s: block device will not support TRIM/DISCARD\n", nopt, strerror(errno));
				candelete = 0;
			}
		}
#endif
	}
	/* delete_alignment is a power of 2 allowing us to use ALIGNDOWN for rounding */
	assert((delete_alignment & (delete_alignment - 1)) == 0);

	if ((delete_zero_buf = malloc(delete_alignment)) == NULL){
		perror("Failed to allocate zeroed buffer for unaligned deletes");
		goto err;
	}
	bzero(delete_zero_buf, delete_alignment);

	/* One and only one handle */
	assert(mbh >= 0 || fd >= 0);

	/*
	 * Deal with raw devices
	 */
	size = sbuf.st_size;
	psectsz = psectoff = 0;
	geom = 0;
	if (fd >= 0 && (map = block_map_open(fd, &size, &bad_map)) != NULL) {
		ro = 1;
		candelete = 0;
	} else if (fd >= 0 && bad_map)
		goto err;
	if (S_ISCHR(sbuf.st_mode)) {
#ifdef __FreeBSD__
		if (ioctl(fd, DIOCGMEDIASIZE, &size) < 0 ||
		    ioctl(fd, DIOCGSECTORSIZE, &sectsz)) {
			perror("Could not fetch dev blk/sector size");
			goto err;
		}
		assert(size != 0);
		assert(sectsz != 0);
		if (ioctl(fd, DIOCGSTRIPESIZE, &psectsz) == 0 && psectsz > 0)
			ioctl(fd, DIOCGSTRIPEOFFSET, &psectoff);
		strlcpy(arg.name, "GEOM::candelete", sizeof(arg.name));
		arg.len = sizeof(arg.value.i);
		if (ioctl(fd, DIOCGATTR, &arg) == 0)
			candelete = arg.value.i;
		if (ioctl(fd, DIOCGPROVIDERNAME, name) == 0)
			geom = 1;
#elif defined(DKIOCGETBLOCKCOUNT)
		blocks = 0;
		if (ioctl(fd, DKIOCGETBLOCKCOUNT, &blocks) < 0 ||
			ioctl(fd, DKIOCGETBLOCKSIZE, &sectsz)) {
			perror("Could not fetch dev blk/sector size");
			goto err;
		}

		assert(blocks != 0);
		assert(sectsz != 0);

		size = blocks * sectsz;
#endif
	} else
		psectsz = sbuf.st_blksize;

	if (ssopt != 0) {
		if (!powerof2(ssopt) || !powerof2(pssopt) || ssopt < 512 ||
		    ssopt > pssopt) {
			fprintf(stderr, "Invalid sector size %d/%d\n",
			    ssopt, pssopt);
			goto err;
		}

		/*
		 * Some backend drivers (e.g. cd0, ada0) require that the I/O
		 * size be a multiple of the device's sector size.
		 *
		 * Validate that the emulated sector size complies with this
		 * requirement.
		 */
		if (S_ISCHR(sbuf.st_mode)) {
			if (ssopt < sectsz || (ssopt % sectsz) != 0) {
				fprintf(stderr, "Sector size %d incompatible "
				    "with underlying device sector size %d\n",
				    ssopt, sectsz);
				goto err;
			}
		}

		sectsz = ssopt;
		psectsz = pssopt;
		psectoff = 0;
	}

	if (writes != NULL) {
		cow = map != NULL ? block_cow_open(writes, fd, size, read_map, map) : block_cow_open(writes, fd, size, read_file, (void *)(intptr_t)fd);
		if (cow == NULL) {
			fprintf(stderr, "%s: %s\r\n", writes, strerror(errno));
			goto err;
		}
		ro = 0;
		candelete = 0;
	}

	bc = calloc(1, sizeof(struct blockif_ctxt));
	if (bc == NULL) {
		perror("calloc");
		goto err;
	}

	bc->bc_magic = (int)BLOCKIF_SIG;
	snprintf(bc->ident, sizeof(bc->ident), "blk:%s", ident);
	bc->bc_fd = fd;
	bc->bc_map = map;
	bc->bc_cow = cow;
#ifdef HAVE_OCAML_QCOW
	bc->bc_mbh = mbh;
#endif
	bc->bc_ischr = S_ISCHR(sbuf.st_mode);
	bc->bc_isgeom = geom;
	bc->bc_candelete = candelete;
	bc->bc_rdonly = ro;
	bc->bc_read_now = (getenv("UVM_VMM_READ_NOW") != NULL ? (ssize_t)atoi(getenv("UVM_VMM_READ_NOW")) : UVM_DISK_READ_NOW_KB) << 10;
	bc->bc_size = size;
	bc->bc_sectsz = sectsz;
	bc->bc_psectsz = (int)psectsz;
	bc->bc_psectoff = (int)psectoff;
	bc->bc_delete_alignment = delete_alignment;
	bc->bc_delete_zero_buf = delete_zero_buf;
	pthread_mutex_init(&bc->bc_cow_mtx, NULL);
	pthread_mutex_init(&bc->bc_mtx, NULL);
	pthread_cond_init(&bc->bc_cond, NULL);
	pthread_cond_init(&bc->bc_done, NULL);
	TAILQ_INIT(&bc->bc_freeq);
	TAILQ_INIT(&bc->bc_pendq);
	TAILQ_INIT(&bc->bc_busyq);
	for (i = 0; i < BLOCKIF_MAXREQ; i++) {
		bc->bc_reqs[i].be_status = BST_FREE;
		TAILQ_INSERT_HEAD(&bc->bc_freeq, &bc->bc_reqs[i], be_link);
	}

	for (i = 0; i < BLOCKIF_NUMTHR; i++) {
		pthread_create(&bc->bc_btid[i], NULL, blockif_thr, bc);
	}
	blockif_listed(bc, true);
	/* A fresh file for the guest's writes is a clone's case too; its last bytes say whose it is. */
	if (!ro && map == NULL)
		uvm_first_write(cow != NULL ? block_cow_fd(cow) : fd);

	return (bc);
err:
	if (cow != NULL)
		block_cow_close(cow);
	if (map != NULL)
		block_map_close(map);
	if (fd >= 0)
		close(fd);
#ifdef HAVE_OCAML_QCOW
	if (mbh >= 0)
		mirage_block_close(mbh);
#endif
	return (NULL);
}

static int
blockif_request(struct blockif_ctxt *bc, struct blockif_req *breq,
		enum blockop op)
{
	int err;

	err = 0;

	pthread_mutex_lock(&bc->bc_mtx);
	if (!TAILQ_EMPTY(&bc->bc_freeq)) {
		/*
		 * Enqueue and inform the block i/o thread
		 * that there is work available
		 */
		if (blockif_enqueue(bc, breq, op))
			pthread_cond_signal(&bc->bc_cond);
	} else {
		/*
		 * Callers are not allowed to enqueue more than
		 * the specified blockif queue limit. Return an
		 * error to indicate that the queue length has been
		 * exceeded.
		 */
		err = E2BIG;
	}
	pthread_mutex_unlock(&bc->bc_mtx);

	return (err);
}

int
blockif_read(struct blockif_ctxt *bc, struct blockif_req *breq)
{

	assert(bc->bc_magic == (int)BLOCKIF_SIG);
	return (blockif_request(bc, breq, BOP_READ));
}

/*
 * UVM_VMM_READ_NOW=KB: a small read is mostly a copy from the host's memory, which takes less time than waking the thread
 * for it. Reads it here if nothing else is under way and returns 1, with 0 or an errno in ERR; there's no callback.
 */
int
blockif_read_now(struct blockif_ctxt *bc, struct blockif_req *breq, int *err)
{
	ssize_t len;

	if (breq->br_resid <= 0 || breq->br_resid > bc->bc_read_now || bc->bc_isgeom ||
	    breq->br_offset < 0 || breq->br_offset > bc->bc_size || breq->br_resid > bc->bc_size - breq->br_offset)
		return (0);
	pthread_mutex_lock(&bc->bc_mtx);
	/* One thread can't take this read out of order; several may. */
	if (BLOCKIF_NUMTHR == 1 && (!TAILQ_EMPTY(&bc->bc_pendq) || !TAILQ_EMPTY(&bc->bc_busyq))) {
		pthread_mutex_unlock(&bc->bc_mtx);
		return (0);
	}
	len = block_preadv(bc, breq->br_iov, breq->br_iovcnt, breq->br_offset);
	*err = len < 0 ? errno : (breq->br_resid -= len) != 0 ? EIO : 0;
	pthread_mutex_unlock(&bc->bc_mtx);
	return (1);
}

int
blockif_write(struct blockif_ctxt *bc, struct blockif_req *breq)
{

	assert(bc->bc_magic == (int)BLOCKIF_SIG);
	return (blockif_request(bc, breq, BOP_WRITE));
}

int
blockif_flush(struct blockif_ctxt *bc, struct blockif_req *breq)
{

	assert(bc->bc_magic == (int)BLOCKIF_SIG);
	return (blockif_request(bc, breq, BOP_FLUSH));
}

int
blockif_delete(struct blockif_ctxt *bc, struct blockif_req *breq)
{

	assert(bc->bc_magic == (int)BLOCKIF_SIG);
	return (blockif_request(bc, breq, BOP_DELETE));
}

int
blockif_cancel(struct blockif_ctxt *bc, struct blockif_req *breq)
{
	struct blockif_elem *be;

	assert(bc->bc_magic == (int)BLOCKIF_SIG);

	pthread_mutex_lock(&bc->bc_mtx);
	/*
	 * Check pending requests.
	 */
	TAILQ_FOREACH(be, &bc->bc_pendq, be_link) {
		if (be->be_req == breq)
			break;
	}
	if (be != NULL) {
		/*
		 * Found it.
		 */
		blockif_complete(bc, be);
		pthread_mutex_unlock(&bc->bc_mtx);

		return (0);
	}

	/*
	 * Check in-flight requests.
	 */
	TAILQ_FOREACH(be, &bc->bc_busyq, be_link) {
		if (be->be_req == breq)
			break;
	}
	if (be == NULL) {
		/*
		 * Didn't find it.
		 */
		pthread_mutex_unlock(&bc->bc_mtx);
		return (EINVAL);
	}

	/*
	 * Wait until it is through with the caller's buffers.
	 */
	while (be->be_req == breq && be->be_status == BST_BUSY)
		pthread_cond_wait(&bc->bc_done, &bc->bc_mtx);

	pthread_mutex_unlock(&bc->bc_mtx);

	/*
	 * The processing thread has done the i/o.  Since it's not
	 * clear if the callback has been invoked yet, return EBUSY.
	 */
	return (EBUSY);
}

int
blockif_close(struct blockif_ctxt *bc)
{
	void *jval;
	int i;

	assert(bc->bc_magic == (int)BLOCKIF_SIG);
	blockif_listed(bc, false);

	/*
	 * Stop the block i/o thread
	 */
	pthread_mutex_lock(&bc->bc_mtx);
	bc->bc_closing = 1;
	pthread_mutex_unlock(&bc->bc_mtx);
	pthread_cond_broadcast(&bc->bc_cond);
	for (i = 0; i < BLOCKIF_NUMTHR; i++)
		pthread_join(bc->bc_btid[i], &jval);

	/* XXX Cancel queued i/o's ??? */

	/*
	 * Release resources
	 */
	bc->bc_magic = 0;
	block_close(bc);
	free(bc);

	return (0);
}

/*
 * Return virtual C/H/S values for a given block. Use the algorithm
 * outlined in the VHD specification to calculate values.
 */
void
blockif_chs(struct blockif_ctxt *bc, uint16_t *c, uint8_t *h, uint8_t *s)
{
	off_t sectors;		/* total sectors of the block dev */
	off_t hcyl;		/* cylinders times heads */
	uint16_t secpt;		/* sectors per track */
	uint8_t heads;

	assert(bc->bc_magic == (int)BLOCKIF_SIG);

	sectors = bc->bc_size / bc->bc_sectsz;

	/* Clamp the size to the largest possible with CHS */
	if (sectors > 65535LL*16*255)
		sectors = 65535LL*16*255;

	if (sectors >= 65536LL*16*63) {
		secpt = 255;
		heads = 16;
		hcyl = sectors / secpt;
	} else {
		secpt = 17;
		hcyl = sectors / secpt;
		heads = (uint8_t)((hcyl + 1023) / 1024);

		if (heads < 4)
			heads = 4;

		if (hcyl >= (heads * 1024) || heads > 16) {
			secpt = 31;
			heads = 16;
			hcyl = sectors / secpt;
		}
		if (hcyl >= (heads * 1024)) {
			secpt = 63;
			heads = 16;
			hcyl = sectors / secpt;
		}
	}

	*c = (uint16_t)(hcyl / heads);
	*h = heads;
	*s = (uint8_t)secpt;
}

/*
 * Accessors
 */
off_t
blockif_size(struct blockif_ctxt *bc)
{

	assert(bc->bc_magic == (int)BLOCKIF_SIG);
	return (bc->bc_size);
}

int
blockif_sectsz(struct blockif_ctxt *bc)
{

	assert(bc->bc_magic == (int)BLOCKIF_SIG);
	return (bc->bc_sectsz);
}

void
blockif_psectsz(struct blockif_ctxt *bc, int *size, int *off)
{

	assert(bc->bc_magic == (int)BLOCKIF_SIG);
	*size = bc->bc_psectsz;
	*off = bc->bc_psectoff;
}

int
blockif_queuesz(struct blockif_ctxt *bc)
{

	assert(bc->bc_magic == (int)BLOCKIF_SIG);
	return (BLOCKIF_MAXREQ - 1);
}

int
blockif_is_ro(struct blockif_ctxt *bc)
{

	assert(bc->bc_magic == (int)BLOCKIF_SIG);
	return (bc->bc_rdonly);
}

int
blockif_candelete(struct blockif_ctxt *bc)
{

	assert(bc->bc_magic == (int)BLOCKIF_SIG);
	return (bc->bc_candelete);
}
