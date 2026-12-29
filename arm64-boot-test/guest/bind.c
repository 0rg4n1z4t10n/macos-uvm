/* uvm-bind FROM TO [FROM TO]...: shows each folder FROM a second time, at TO/d/ and its own name, with the kernel's own nullfs. So what lies under a new mount at FROM can still be reached. */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/param.h>

int main(int argc, char **argv) {
    int bad = argc < 3 || !(argc & 1);
    for (int i = 1; i + 1 < argc; i += 2) {
        struct { uint64_t flags; char path[MAXPATHLEN]; } what = {0};
        strlcpy(what.path, argv[i], sizeof what.path);
        if (mount("nullfs", argv[i + 1], MNT_RDONLY | MNT_DONTBROWSE, &what)) perror(argv[i + 1]), bad = 1;
    }
    return bad;
}
