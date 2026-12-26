/* uvm-any LIBRARY ARGUMENTS: runs the main function of a library with the rights that this program has in the guest. A remote session can so try a changed uvm-window there: the
 * guest gives those rights only to programs that came with the start. */
#include <dlfcn.h>
#include <stdio.h>

int main(int argc, char **argv) {
    if (argc < 2) return 64;
    void *l = dlopen(argv[1], RTLD_NOW | RTLD_GLOBAL);
    int (*start)(int, char **) = l ? (int (*)(int, char **))dlsym(l, "uvm_main") : NULL;
    if (!start) return fprintf(stderr, "%s\n", dlerror()), 1;
    return start(argc - 1, argv + 1);
}
