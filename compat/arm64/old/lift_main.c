#include "lift.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static bool from_file(void *ctx, uint64_t at, void *to, size_t n) {
    for (uint8_t *p = to; n;) {
        ssize_t some = pread(*(int *)ctx, p, n, (off_t)at);
        if (some <= 0) return false;
        p += some, at += (uint64_t)some, n -= (size_t)some;
    }
    return true;
}

int main(int argc, char **argv) {
    static const char *const both[] = {
        "/System/Library/Extensions/AppleParavirtGPUMetal.bundle/Contents/Resources/libAppleParavirtCompilerPlugin.dylib",
        "/System/Library/PrivateFrameworks/MetalSerializer.framework/Versions/A/MetalSerializer",
    };
    if (argc < 3) return fprintf(stderr, "usage: %s LIBRARY-CACHE FOLDER [LIBRARY...]\nWrites each library to its path under FOLDER and prints the checksum for the trust list.\n", argv[0]), 2;
    int fd = open(argv[1], O_RDONLY);
    if (fd < 0) return perror(argv[1]), 1;
    int count = argc > 3 ? argc - 3 : 2;
    const char *const *list = argc > 3 ? (const char *const *)argv + 3 : both;
    for (int i = 0; i < count; i++) {
        char out[2048], why[200] = "";
        uint8_t hash[20];
        if ((size_t)snprintf(out, sizeof out, "%s%s", argv[2], list[i]) >= sizeof out) return 1;
        for (char *p = out + 1; (p = strchr(p, '/')); p++) *p = 0, mkdir(out, 0755), *p = '/';
        if (!lift(from_file, &fd, list[i], out, hash, why)) return fprintf(stderr, "error: %s: %s\n", list[i], why), 1;
        chmod(out, 0755);
        for (int k = 0; k < 20; k++) printf("%02x", hash[k]);
        printf(" %s\n", list[i]);
        fprintf(stderr, "%s: %s\n", strrchr(list[i], '/') + 1, why);
    }
    return 0;
}
