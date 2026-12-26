/* The extended attribute calls uvm-vmm uses, for the Linux compile check. */
#pragma once
#include <sys/types.h>

#define XATTR_NOFOLLOW 1
#define XATTR_CREATE 2
#define XATTR_REPLACE 4

ssize_t fgetxattr(int fd, const char *name, void *value, size_t size, uint32_t position, int options);
int fsetxattr(int fd, const char *name, const void *value, size_t size, uint32_t position, int options);
ssize_t flistxattr(int fd, char *names, size_t size, int options);
int fremovexattr(int fd, const char *name, int options);
int setxattr(const char *path, const char *name, const void *value, size_t size, uint32_t position, int options);
