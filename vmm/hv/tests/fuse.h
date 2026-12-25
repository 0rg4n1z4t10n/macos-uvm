#pragma once
/* The guest's side of the FUSE protocol, as much of it as the tests say. */
#include <errno.h>
#include <stdint.h>
#include <xhyve/fuse_server.h>

#ifdef __APPLE__
/* Errors reach the guest as Linux's numbers. */
#undef ENAMETOOLONG
#define ENAMETOOLONG 36
#undef ENOSYS
#define ENOSYS 38
#undef ENOTEMPTY
#define ENOTEMPTY 39
#undef ELOOP
#define ELOOP 40
#undef ENODATA
#define ENODATA 61
#undef EPROTO
#define EPROTO 71
#undef ENOTSUP
#define ENOTSUP 95
#undef ESTALE
#define ESTALE 116
#endif

enum {
	LOOKUP = 1, FORGET = 2, GETATTR = 3, SETATTR = 4, READLINK = 5, SYMLINK = 6, MKNOD = 8, MKDIR = 9, UNLINK = 10, RMDIR = 11,
	RENAME = 12, LINK = 13, OPEN = 14, READ = 15, WRITE = 16, STATFS = 17, RELEASE = 18, FSYNC = 20, SETXATTR = 21,
	GETXATTR = 22, LISTXATTR = 23, REMOVEXATTR = 24, FLUSH = 25, INIT = 26, OPENDIR = 27, READDIR = 28, RELEASEDIR = 29,
	FSYNCDIR = 30, ACCESS = 34, CREATE = 35, INTERRUPT = 36, DESTROY = 38, BATCH_FORGET = 42, FALLOCATE = 43,
	READDIRPLUS = 44, RENAME2 = 45, LSEEK = 46, SYNCFS = 50,
};

struct fin { uint32_t len, opcode; uint64_t unique, nodeid; uint32_t uid, gid, pid, padding; };
struct fout { uint32_t len; int32_t error; uint64_t unique; };
struct fattr {
	uint64_t ino, size, blocks, atime, mtime, ctime;
	uint32_t atimensec, mtimensec, ctimensec, mode, nlink, uid, gid, rdev, blksize, flags;
};
struct fentry { uint64_t nodeid, generation, entry_valid, attr_valid; uint32_t entry_nsec, attr_nsec; struct fattr attr; };
struct fattr_out { uint64_t valid; uint32_t nsec, dummy; struct fattr attr; };
struct fopen_out { uint64_t fh; uint32_t flags, padding; };
struct fcreated { struct fentry entry; struct fopen_out open; };
struct finit { uint32_t major, minor, max_readahead, flags; };
struct finit_out { uint32_t major, minor, max_readahead, flags; uint16_t background, congestion; uint32_t max_write, gran;
	uint16_t pages, align; uint32_t unused[8]; };
struct fsetattr { uint32_t valid, padding; uint64_t fh, size, lock_owner, atime, mtime, ctime;
	uint32_t atimensec, mtimensec, ctimensec, mode, unused4, uid, gid, unused5; };
struct fio { uint64_t fh, offset; uint32_t size, io_flags; uint64_t lock_owner; uint32_t flags, padding; };
struct fdirent { uint64_t ino, off; uint32_t namelen, type; char name[]; };
