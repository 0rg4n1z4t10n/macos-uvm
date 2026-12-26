/* A disk whose blocks lie in files of the host: made by hostfs.c, read by uvm-vmm's block_if.c.
 * Numbers are little-endian. Runs are in the order of the disk and don't overlap; between them the
 * disk is zero. A file that no longer has the size and time noted here must not be used. */
#ifndef HOSTFS_H
#define HOSTFS_H
#include <stdint.h>

#define MAP_MAGIC "UVMMAP1"

struct map_header {
	char magic[8];
	uint64_t disk;                 /* size of the disk */
	uint64_t nruns, runs_at;       /* struct map_run */
	uint64_t nfiles, files_at;     /* struct map_file */
	uint64_t names_at, names_len;  /* paths, each ending in a zero byte */
};

struct map_run {
	uint64_t disk, len, where;     /* LEN bytes of the disk from DISK on are in FILE from WHERE on */
	uint32_t file, reserved;       /* 0 is the map itself, N the Nth of the files */
};

struct map_file {
	uint64_t name;                 /* offset in the names */
	uint64_t size, mtime, inode;   /* mtime in nanoseconds */
};
int hfs_clean(const char *path);
#endif
