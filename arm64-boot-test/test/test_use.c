/* Two programs in one version's folder: src/use.c. */
#include "../src/use.h"
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

static int bad;
static void is(bool got, const char *what) { if (!got) bad++; printf("%s: %s\n", got ? "right" : "WRONG", what); }
static char folder[] = "/tmp/uvm-use-XXXXXX";

/* Another program that does WHAT, says so and stays. */
static pid_t other(int (*what)(const char *)) {
    int said[2];
    char c;
    if (pipe(said)) exit(1);
    pid_t p = fork();
    if (!p) {
        what(folder);
        (void)!write(said[1], "x", 1);
        pause();
        _exit(0);
    }
    (void)!read(said[0], &c, 1);
    close(said[0]), close(said[1]);
    return p;
}
static void end(pid_t p) { kill(p, SIGKILL), waitpid(p, NULL, 0); }
static bool in_another(bool (*what)(const char *)) {
    int status;
    pid_t p = fork();
    if (!p) _exit(what(folder));
    waitpid(p, &status, 0);
    return WIFEXITED(status) && WEXITSTATUS(status);
}
static bool can_begin(const char *f) { return !use_begin(f); }
static int takes_all(const char *f) { return use_none(f); }
static bool waits(const char *f) { return alarm(1), use_making(f) >= 0; }

int main(void) {
    if (!mkdtemp(folder)) return 1;
    is(in_another(use_none), "nobody uses a new folder");
    pid_t a = other(use_begin);
    is(!in_another(use_none), "a start uses it");
    is(in_another(can_begin), "a second start may too");
    end(a);
    is(in_another(use_none), "after its end nobody does, however it ended");
    a = other(takes_all);
    is(!in_another(can_begin), "nothing starts from files that are being deleted");
    end(a);
    a = other(use_making);
    is(in_another(can_begin), "while one makes files another may begin");
    is(!in_another(waits), "but not make files too");
    end(a);
    is(in_another(waits), "until the first is done");
    printf("the use of a version's folder: %d wrong\n", bad);
    return bad != 0;
}
