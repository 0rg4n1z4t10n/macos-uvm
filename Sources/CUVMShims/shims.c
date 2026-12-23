#include "CUVMShims.h"

#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <util.h>
#if __has_include(<sys/vsock.h>)
#include <sys/vsock.h>
#define UVM_HAVE_VSOCK_H 1
#endif
#else
#include <pty.h>
#if __has_include(<linux/vm_sockets.h>)
#include <linux/vm_sockets.h>
#define UVM_HAVE_VSOCK_H 1
#endif
#endif

#ifndef AF_VSOCK
#define AF_VSOCK 40
#endif
#ifndef VMADDR_CID_ANY
#define VMADDR_CID_ANY 0xFFFFFFFFu
#endif

#if !defined(UVM_HAVE_VSOCK_H)
#if defined(__APPLE__)
struct sockaddr_vm {
    uint8_t svm_len;
    sa_family_t svm_family;
    uint16_t svm_reserved1;
    uint32_t svm_port;
    uint32_t svm_cid;
};
#else
struct sockaddr_vm {
    sa_family_t svm_family;
    unsigned short svm_reserved1;
    unsigned int svm_port;
    unsigned int svm_cid;
    unsigned char svm_zero[16 - sizeof(sa_family_t) - sizeof(unsigned short) - 2 * sizeof(unsigned int)];
};
#endif
#endif

int uvm_vsock_listen(uint32_t port, int backlog) {
    int fd = socket(AF_VSOCK, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    struct sockaddr_vm addr;
    memset(&addr, 0, sizeof(addr));
#if defined(__APPLE__)
    addr.svm_len = sizeof(addr);
#endif
    addr.svm_family = AF_VSOCK;
    addr.svm_port = port;
    addr.svm_cid = VMADDR_CID_ANY;
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        int saved = errno;
        close(fd);
        errno = saved;
        return -1;
    }
    if (listen(fd, backlog) != 0) {
        int saved = errno;
        close(fd);
        errno = saved;
        return -1;
    }
    return fd;
}

#include <netinet/in.h>

int uvm_tcp_listen(uint16_t port, int backlog) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(fd, backlog) != 0) {
        int saved = errno;
        close(fd);
        errno = saved;
        return -1;
    }
    return fd;
}

static void child_setup_and_exec(const char *path, char *const argv[], char *const envp[],
                                 const char *cwd, uid_t uid, gid_t gid, const char *user_name) {
    /* Restore default signal handling in the child. */
    signal(SIGPIPE, SIG_DFL);
    signal(SIGINT, SIG_DFL);
    signal(SIGTERM, SIG_DFL);
    signal(SIGCHLD, SIG_DFL);
    sigset_t set;
    sigemptyset(&set);
    sigprocmask(SIG_SETMASK, &set, NULL);

    if (gid != (gid_t)-1) {
        if (user_name != NULL) {
            if (initgroups(user_name, (int)gid) != 0) _exit(126);
        }
        if (setgid(gid) != 0) _exit(126);
    }
    if (uid != (uid_t)-1) {
        if (setuid(uid) != 0) _exit(126);
    }
    if (cwd != NULL && cwd[0] != '\0') {
        if (chdir(cwd) != 0) _exit(126);
    }
    execve(path, argv, envp);
    _exit(errno == ENOENT ? 127 : 126);
}

pid_t uvm_spawn(const char *path, char *const argv[], char *const envp[], const char *cwd,
                uid_t uid, gid_t gid, const char *user_name, int use_pty,
                unsigned short rows, unsigned short cols,
                int *fd_in, int *fd_out, int *fd_err) {
    if (use_pty) {
        int master = -1;
        struct winsize ws;
        memset(&ws, 0, sizeof(ws));
        ws.ws_row = rows ? rows : 24;
        ws.ws_col = cols ? cols : 80;
        pid_t pid = forkpty(&master, NULL, NULL, &ws);
        if (pid < 0) return -1;
        if (pid == 0) {
            child_setup_and_exec(path, argv, envp, cwd, uid, gid, user_name);
        }
        *fd_in = master;
        *fd_out = master;
        *fd_err = -1;
        return pid;
    }

    int pin[2], pout[2], perr[2];
    if (pipe(pin) != 0) return -1;
    if (pipe(pout) != 0) { close(pin[0]); close(pin[1]); return -1; }
    if (pipe(perr) != 0) { close(pin[0]); close(pin[1]); close(pout[0]); close(pout[1]); return -1; }

    pid_t pid = fork();
    if (pid < 0) {
        int saved = errno;
        close(pin[0]); close(pin[1]); close(pout[0]); close(pout[1]); close(perr[0]); close(perr[1]);
        errno = saved;
        return -1;
    }
    if (pid == 0) {
        setsid();
        dup2(pin[0], 0);
        dup2(pout[1], 1);
        dup2(perr[1], 2);
        close(pin[0]); close(pin[1]); close(pout[0]); close(pout[1]); close(perr[0]); close(perr[1]);
        child_setup_and_exec(path, argv, envp, cwd, uid, gid, user_name);
    }
    close(pin[0]);
    close(pout[1]);
    close(perr[1]);
    fcntl(pin[1], F_SETFD, FD_CLOEXEC);
    fcntl(pout[0], F_SETFD, FD_CLOEXEC);
    fcntl(perr[0], F_SETFD, FD_CLOEXEC);
    *fd_in = pin[1];
    *fd_out = pout[0];
    *fd_err = perr[0];
    return pid;
}

int uvm_set_winsize(int fd, unsigned short rows, unsigned short cols) {
    struct winsize ws;
    memset(&ws, 0, sizeof(ws));
    ws.ws_row = rows;
    ws.ws_col = cols;
    return ioctl(fd, TIOCSWINSZ, &ws);
}

int uvm_get_winsize(int fd, unsigned short *rows, unsigned short *cols) {
    struct winsize ws;
    if (ioctl(fd, TIOCGWINSZ, &ws) != 0) return -1;
    *rows = ws.ws_row;
    *cols = ws.ws_col;
    return 0;
}

int uvm_wait_exit(pid_t pid) {
    int status = 0;
    for (;;) {
        pid_t r = waitpid(pid, &status, 0);
        if (r == pid) break;
        if (r < 0 && errno == EINTR) continue;
        return -1;
    }
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    return -1;
}

int uvm_daemonize_stdio(const char *log_path) {
    setsid();
    int devnull = open("/dev/null", O_RDWR);
    if (devnull >= 0) {
        dup2(devnull, 0);
    }
    int logfd = log_path ? open(log_path, O_WRONLY | O_CREAT | O_APPEND, 0644) : -1;
    if (logfd < 0) logfd = devnull;
    if (logfd >= 0) {
        dup2(logfd, 1);
        dup2(logfd, 2);
    }
    if (devnull > 2) close(devnull);
    if (logfd > 2 && logfd != devnull) close(logfd);
    return 0;
}
