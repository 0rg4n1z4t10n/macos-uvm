#ifndef CUVMSHIMS_H
#define CUVMSHIMS_H

#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Creates a vsock stream socket bound to `port` on any CID and listening.
/// Returns the listening fd, or -1 with errno set.
int uvm_vsock_listen(uint32_t port, int backlog);

/// Creates a TCP listening socket on all IPv4 addresses. Returns the fd or -1.
int uvm_tcp_listen(uint16_t port, int backlog);

/// Listens on a numeric IPv4 or IPv6 address (`backlog` > 0), or connects to it (0). Returns the fd, or -1 with errno
/// set (EINVAL for a name).
int uvm_tcp_open(const char *address, uint16_t port, int backlog);

/// The port a TCP socket is bound to, 0 on error.
uint16_t uvm_tcp_port(int fd);

/// Closes a TCP connection so that the other side sees it break off, not end.
void uvm_tcp_reset(int fd);

/// Carries bytes between a TCP connection and a tunnel to the other machine (vsock or a Unix socket) until both
/// directions have ended, and closes both. Each direction ends on its own; a connection that breaks off on one side
/// does on the other. `first` goes to the TCP connection ahead of what the tunnel brings. The tunnel is closed only
/// `linger_ms` after an orderly end, as closing a vsock can cost the host what it hasn't taken yet.
/// Returns 0 after an orderly end.
int uvm_relay(int tcp, int tunnel, const void *first, size_t length, unsigned linger_ms);

/// Spawns `path` with `argv` and `envp` (both NULL-terminated).
/// If `use_pty` is non-zero, the child gets a new session with a pseudo-terminal
/// as its controlling terminal; `*fd_in` and `*fd_out` are both the pty master
/// and `*fd_err` is -1. Otherwise three pipes are created.
/// If `uid` / `gid` are not (uid_t)-1 / (gid_t)-1 the child switches to them
/// (initgroups is called with `user_name` when it is not NULL).
/// Returns the child pid, or -1 with errno set.
pid_t uvm_spawn(const char *path,
                char *const argv[],
                char *const envp[],
                const char *cwd,
                uid_t uid,
                gid_t gid,
                const char *user_name,
                int use_pty,
                unsigned short rows,
                unsigned short cols,
                int *fd_in,
                int *fd_out,
                int *fd_err);

/// Sets the window size of a terminal.
int uvm_set_winsize(int fd, unsigned short rows, unsigned short cols);

/// Reads the window size of a terminal. Returns 0 on success.
int uvm_get_winsize(int fd, unsigned short *rows, unsigned short *cols);

/// Waits for `pid` and returns its exit code (128 + signal when signalled).
int uvm_wait_exit(pid_t pid);

/// Detaches the calling process from its controlling terminal (setsid) and
/// redirects stdin/stdout/stderr to /dev/null and `log_path`.
int uvm_daemonize_stdio(const char *log_path);

#ifdef __cplusplus
}
#endif

#endif
