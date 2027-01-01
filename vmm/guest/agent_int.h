#ifndef UVM_AGENT_INT_H
#define UVM_AGENT_INT_H

#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

#include "json.h"

#define AGENT_VERSION 1

enum frame_type {
	F_REQUEST = 1, F_STDIN, F_STDIN_CLOSE, F_STDOUT, F_STDERR, F_EXIT, F_RESIZE, F_ERROR,
	F_SIGNAL, F_RESPONSE,
	F_ACK, F_CLOSE		/* only between the two ends of a mux link */
};

#define FRAME_HDR 5
#define IO_BUF (256 * 1024)
#define MAX_REQUEST (4 * 1024 * 1024)
#define MAX_CONTROL (64 * 1024)
#define MAX_STDIN (16 * 1024 * 1024)

struct agent_times {
	uint64_t start_ns, listen_ns;
	double start_wall;
};
extern struct agent_times agent_times;

void agent_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
uint64_t now_ns(void);
void sleep_ms(int ms);
void put_be32(uint8_t *p, uint32_t v);
uint32_t get_be32(const uint8_t *p);
int set_flag(int fd, int nonblock);
int set_cloexec(int fd);
/* Signals stay blocked in the new thread: see conn_write. */
int start_thread(pthread_t *t, void *(*fn)(void *), void *arg);
int agent_ready_json(char *out, size_t cap);
int agent_info_json(char *out, size_t cap);

/* IO_BUF-sized buffers, recycled so that a command doesn't page in new ones. */
uint8_t *buf_get(void);
void buf_put(uint8_t *b);

/* --- frame parser --- */

struct parser_ev {
	int type;
	uint8_t *data;		/* F_STDIN: a piece of the payload; others: all of it, NUL-terminated */
	size_t len;
};

struct frame_parser {
	uint8_t hdr[FRAME_HDR];
	unsigned hlen;
	uint32_t left;
	uint8_t *acc;
	size_t acclen, acccap;
};

/* Takes bytes from *p. Returns 1 with an event, 0 when it needs more bytes, -1
 * on a bad frame. An event's data is valid until the next call. */
int frame_next(struct frame_parser *fp, uint8_t **p, size_t *n, struct parser_ev *ev);
void frame_free(struct frame_parser *fp);

/* --- one operation's connection --- */

struct mux_stream;

struct conn {
	int fd;			/* frames from the host; to it too, unless muxed */
	struct mux_stream *mux;	/* set when frames to the host go over a mux link */
	struct frame_parser fp;
	uint8_t *in;		/* IO_BUF bytes, unparsed input at in[pos..end) */
	size_t pos, end;
	uint32_t unacked;
	int dead;		/* a write failed; only the writing thread uses it */
};

/* Runs one operation, then closes and frees the connection. */
void conn_serve(int fd, struct mux_stream *mux);
/* Next event, reading as needed. 1, or 0 at the end of the stream or on a bad frame. */
int conn_next(struct conn *c, struct parser_ev *ev);
/* Reads more into the buffer without blocking: 1 progress or nothing yet, 0 end. */
int conn_fill(struct conn *c);
/* One or more whole frames, contiguous. */
int conn_write(struct conn *c, uint8_t *frames, size_t len);
int conn_send(struct conn *c, int type, const void *data, size_t len);
int conn_sendf(struct conn *c, int type, const char *fmt, ...) __attribute__((format(printf, 3, 4)));
void conn_consumed(struct conn *c, size_t n);
void conn_linger(struct conn *c, int ms);

/* How long a finished connection waits for the host to take the rest of the
 * output and close. */
#define LINGER_MS 300000

void shutdown_serve(struct conn *c);
extern int agent_signature;	/* commands wait for signature_wait() */
extern int agent_fixed;	/* commands and what they start get the same addresses each time */
extern int agent_layers;	/* as many are mounted before a command runs */
void exec_serve(struct conn *c, struct json *req);
void put_serve(struct conn *c, struct json *req);
void get_serve(struct conn *c, struct json *req);
void connect_serve(struct conn *c, struct json *req);
void refresh_serve(struct conn *c, struct json *req);
/* Returns once this macOS knows what the host has changed in shared folders until now. */
void shares_settle(void);

/* --- accounts and processes --- */

struct account {
	uid_t uid;
	gid_t gid;
	int change;		/* the command runs as someone other than us */
	int member_lookup;	/* let the kernel ask opendirectoryd about more groups */
	int ngroups;
	gid_t groups[16];
	char name[128], home[1024], shell[256];
};

/* user may be NULL, a name, or a number; either may be followed by :GID. */
int account_find(const char *user, struct account *a);

struct spawn_req {
	const char *path, *cwd;
	char **argv, **envp;
	const struct account *acct;
	int tty;
	unsigned short rows, cols;
};

struct child {
	pid_t pid;
	int in, out, err;	/* our ends, non-blocking; for a tty, in and out are its master, err is -1 */
	int exitfd;		/* readable once the process has exited */
	int exited;		/* it had already when exitfd was to be set up */
};

/* 0, or -1 with errno set. */
int child_spawn(const struct spawn_req *r, struct child *c);
void child_resize(int master, int rows, int cols);
/* Signals (0: doesn't) every process of session sid that is still running and
 * returns how many there were. */
int session_signal(pid_t sid, int sig);

/* --- mux --- */

/* A stream over a disk that the host reads and writes too; "disk" looks for it. */
int line_open(const char *path);
int mux_start(const char *device);
int mux_send(struct mux_stream *s, int type, const void *data, size_t len);
void mux_finish(struct mux_stream *s);

#endif
