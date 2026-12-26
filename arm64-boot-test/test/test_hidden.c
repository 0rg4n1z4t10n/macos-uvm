/* Case F2 of docs/apple-silicon/window-tests.md: a disk that lacks a file of the folder below it is found out, and one that has more isn't. */
#include <assert.h>
#include <stdlib.h>
#include <unistd.h>
#include "../src/hidden.h"

int main(void) {
    char at[] = "/tmp/uvm-hidden-XXXXXX";
    assert(mkdtemp(at) && !chdir(at));
    assert(!system("mkdir -p a/Q.framework/Versions/A a/S; echo x > a/Q.framework/Versions/A/shaders; ln -s nowhere a/S/link; cp -a a b; mkdir b/More; echo y > b/More/x; cp -a a c; rm -r c/Q.framework; ln -s ../a/More c/Q.framework"));
    assert(!hidden("a", "b"));
    assert(!unlink("b/S/link") && hidden("a", "b") == 1);
    assert(hidden("a", "c") == 3);
    assert(hidden("none", "b") < 0);
    assert(!system("rm -r a b c"));
    assert(!chdir("/") && !rmdir(at));
    puts("hidden files: ok");
}
