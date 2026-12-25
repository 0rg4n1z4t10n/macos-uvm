#include "../src/ask.h"
#include "../src/bridge.h"
#include <assert.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

/* usage: test_bridge "AGENT COMMAND" UVM-REMOTE "PUBLIC KEY": prints the port through which SSH reaches uvm-remote under the real agent, until its input ends. */
int main(int argc, char **argv) {
    char dir[] = "/tmp/ask-XXXXXX", cmd[512], agent[128], request[512];
    assert(argc > 3 && mkdtemp(dir));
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
    int port;
    signal(SIGPIPE, SIG_IGN);
    snprintf(request, sizeof request, "{\"op\":\"exec\",\"argv\":[\"%s\",\"%s\"]}", argv[2], argv[3]);
    bridge_vm(dir);
    assert(bridge_open(request, &port) >= 0);
    printf("port %d\n", port);
    fflush(stdout);
    while (getchar() != EOF) {}
    kill(a, 9), kill(p, 9);
    return 0;
}
