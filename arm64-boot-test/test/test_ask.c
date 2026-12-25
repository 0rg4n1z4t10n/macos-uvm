#include "../src/ask.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

/* usage: test_ask "AGENT COMMAND": the real agent on a Unix socket, behind a stand-in for the device's connect socket. */
int main(int argc, char **argv) {
    char dir[] = "/tmp/ask-XXXXXX", cmd[512], agent[128], out[4096];
    assert(argc > 1 && mkdtemp(dir));
    snprintf(agent, sizeof agent, "%s/agent", dir);
    int ready = ask_listen(dir, 7071);
    assert(ready >= 0);
    snprintf(cmd, sizeof cmd, "exec %s --no-vsock --unix %s --ready %s/00000002.00001b9f", argv[1], agent, dir);
    pid_t a = fork();
    if (!a) execl("/bin/sh", "sh", "-c", cmd, NULL), _exit(1);
    assert(!ask_ready(ready, 5000));
    struct sockaddr_un u = {.sun_family = AF_UNIX};
    snprintf(u.sun_path, sizeof u.sun_path, "%s/connect", dir);
    int l = socket(AF_UNIX, SOCK_STREAM, 0);
    assert(!bind(l, (struct sockaddr *)&u, sizeof u) && !listen(l, 4));
    pid_t p = fork();
    if (!p) {
        for (int c; (c = accept(l, NULL, NULL)) >= 0; close(c)) {
            char hello[19] = "";
            assert(read(c, hello, 18) == 18 && !strcmp(hello, "00000003.00001b9e\n"));
            struct sockaddr_un t = {.sun_family = AF_UNIX};
            snprintf(t.sun_path, sizeof t.sun_path, "%s", agent);
            int s = socket(AF_UNIX, SOCK_STREAM, 0);
            assert(!connect(s, (struct sockaddr *)&t, sizeof t));
            if (!fork()) {
                char b[4096];
                if (!fork()) for (ssize_t n; (n = read(c, b, sizeof b)) > 0;) assert(write(s, b, (size_t)n) == n);
                for (ssize_t n; (n = read(s, b, sizeof b)) > 0;) assert(write(c, b, (size_t)n) == n);
                _exit(0);
            }
            close(s);
        }
        _exit(0);
    }
    assert(ask_run(dir, 3, 7070, "{\"op\":\"exec\",\"argv\":[\"/bin/echo\",\"hello\"]}", out, sizeof out, 5000) == 0 && !strcmp(out, "hello\n"));
    assert(ask_run(dir, 3, 7070, "{\"op\":\"exec\",\"argv\":[\"/bin/sh\",\"-c\",\"exit 3\"]}", out, sizeof out, 5000) == 3);
    assert(ask_run(dir, 3, 7070, "{\"op\":\"exec\",\"argv\":[\"/no/such\"]}", out, sizeof out, 5000) == 127 && out[0]);
    char kind, piece[512];
    int fd = ask_open(dir, 3, 7070, "{\"op\":\"exec\",\"argv\":[\"/bin/sh\",\"-c\",\"while read l; do echo got $l; [ $l = end ] && exit 3; done\"]}");
    assert(fd >= 0);
    for (int i = 0; i < 2; i++) {
        assert(!ask_send(fd, i ? "end\n" : "one\n", 4));
        assert(ask_next(fd, &kind, piece, sizeof piece) == 8 && kind == ASK_STDOUT && !strcmp(piece, i ? "got end\n" : "got one\n"));
    }
    assert(ask_next(fd, &kind, piece, sizeof piece) > 0 && kind == ASK_EXIT && strstr(piece, "3"));
    assert(ask_next(fd, &kind, piece, sizeof piece) == -1);
    close(fd);
    kill(a, 9), kill(p, 9);
    puts("ask: ok");
    return 0;
}
