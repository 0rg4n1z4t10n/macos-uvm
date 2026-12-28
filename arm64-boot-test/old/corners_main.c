#include "corners.h"
#include <stdio.h>
#include <stdlib.h>

int main(int n, char **a) {
    if (n != 3) return fprintf(stderr, "uvm-old-corners FILE OUT: the Metal file for a VM's card with the answer that macOS 11 lacks; sign OUT afterwards\n"), 2;
    FILE *f = fopen(a[1], "rb");
    if (!f) return perror(a[1]), 1;
    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    rewind(f);
    uint8_t *data = malloc((size_t)size + 1);
    char why[200];
    if (!data || fread(data, 1, (size_t)size, f) != (size_t)size) return perror(a[1]), 1;
    fclose(f);
    bool ok = corners(data, (size_t)size, why);
    printf("%s: %s\n", ok ? "done" : "left alone", why);
    if (!ok) return 1;
    f = fopen(a[2], "wb");
    if (!f || fwrite(data, 1, (size_t)size, f) != (size_t)size || fclose(f)) return perror(a[2]), 1;
    return 0;
}
