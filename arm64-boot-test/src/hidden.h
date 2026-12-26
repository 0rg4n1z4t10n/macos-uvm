#pragma once
#include <ftw.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>

/* A disk mounted over a folder hides what was there, so it has to bring all of it along. Without one of recovery's files for drawing, for example, macOS has no window server. */
static size_t hidden_start;
static const char *hidden_by;
static int hidden_count;

static int is_hidden(const char *path, const struct stat *s, int kind, struct FTW *f) {
    char there[4096];
    struct stat t;
    (void)s, (void)kind, (void)f;
    snprintf(there, sizeof there, "%s%s", hidden_by, path + hidden_start);
    if (!lstat(there, &t)) return 0;
    if (hidden_count++ < 10) fprintf(stderr, "error: %s is missing\n", there);
    return 0;
}

/* How many of a folder's files a disk mounted over it would hide, or less than 0. */
static int hidden(const char *folder, const char *disk) {
    hidden_start = strlen(folder), hidden_by = disk, hidden_count = 0;
    return nftw(folder, is_hidden, 32, FTW_PHYS) ? -1 : hidden_count;
}
