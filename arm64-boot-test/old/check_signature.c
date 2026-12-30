/* check_signature KERNEL...: whether each of Apple's kernels gets the way out for a wrong signature (wrong_signature_ends_program in place.c), once and only once. Runs nothing of it. */
#include "place.c"
#include <stdio.h>

int main(int argc, char **argv) {
    int bad = argc < 2;
    for (int i = 1; i < argc; i++) {
        FILE *f = fopen(argv[i], "rb");
        if (!f) return 2;
        fseek(f, 0, SEEK_END);
        size_t n = (size_t)ftell(f), changed = 0;
        uint8_t *k = malloc(n), *was = malloc(n);
        rewind(f);
        if (fread(k, 1, n, f) != n) return 2;
        fclose(f);
        memcpy(was, k, n);
        int first = wrong_signature_ends_program(k, n), again = wrong_signature_ends_program(k, n);
        for (size_t p = 0; p < n; p++) changed += k[p] != was[p];
        printf("%s: %d, again %d, %zu bytes changed\n", argv[i], first, again, changed);
        bad |= !first || again || !changed || changed > 4;
    }
    return bad;
}
