// What Swift can't call or read by itself: functions with open argument lists.
#pragma once
#include <fcntl.h>
#include <sys/ioctl.h>

static inline int shim_open(const char *path, int flags, mode_t mode) { return open(path, flags, mode); }
static inline int shim_openat(int folder, const char *path, int flags, mode_t mode) { return openat(folder, path, flags, mode); }
static inline int shim_fcntl(int fd, int command, long value) { return fcntl(fd, command, value); }
static inline int shim_ioctl(int fd, unsigned long request, long value) { return ioctl(fd, request, value); }
