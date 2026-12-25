#include "agent_int.h"
#include "uvm.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

#ifndef POLLRDHUP
#define POLLRDHUP 0
#endif

#define STDIN_MAX (1024 * 1024)
#define HUP_GRACE_MS 500
#define STUCK_MS 1000
/* Processes left behind may still hold the output open after the command has
 * exited: how long they can be silent, and how long they can go on. */
#define DRAIN_QUIET_MS 250
#define DRAIN_MAX_MS 5000

struct exec {
	struct conn *c;
	struct child ch;
	int tty;

	/* stdin the command hasn't taken yet, at q[qpos..qend) */
	uint8_t *q;
	size_t qpos, qend, qcap;
	int close_stdin;

	pthread_mutex_t lock;
	pthread_cond_t cond;
	int gone;		/* the host left before the command ended */
	int swept;		/* and everything the command started has been killed */
	int reaped;		/* its pid may belong to someone else now */
	int output_done;
	int input_done;
};

static void cond_wait_until(struct exec *x, uint64_t deadline)
{
	uint64_t now = now_ns(), left = deadline > now ? deadline - now : 0;
	struct timespec ts;
#ifdef __APPLE__
	ts.tv_sec = (time_t)(left / 1000000000);
	ts.tv_nsec = (long)(left % 1000000000);
	pthread_cond_timedwait_relative_np(&x->cond, &x->lock, &ts);
#else
	struct timeval tv;
	gettimeofday(&tv, NULL);
	left += (uint64_t)tv.tv_usec * 1000;
	ts.tv_sec = tv.tv_sec + (time_t)(left / 1000000000);
	ts.tv_nsec = (long)(left % 1000000000);
	pthread_cond_timedwait(&x->cond, &x->lock, &ts);
#endif
}

/* --- input: host to command --- */

static void stdin_shut(struct exec *x)
{
	if (x->ch.in >= 0)
		close(x->ch.in);
	x->ch.in = -1;
	conn_consumed(x->c, x->qend - x->qpos);
	x->qpos = x->qend = 0;
}

static size_t stdin_write(struct exec *x, const uint8_t *p, size_t n)
{
	size_t done = 0;
	while (done < n && x->ch.in >= 0) {
		ssize_t r = write(x->ch.in, p + done, n - done);
		if (r > 0)
			done += (size_t)r;
		else if (r < 0 && errno == EINTR)
			continue;
		else if (r < 0 && errno == EAGAIN)
			break;
		else
			stdin_shut(x);
	}
	if (x->ch.in < 0)
		done = n;
	conn_consumed(x->c, done);
	return done;
}

static void stdin_flush(struct exec *x)
{
	if (x->qpos < x->qend) {
		size_t n = stdin_write(x, x->q + x->qpos, x->qend - x->qpos);
		if (x->ch.in >= 0)
			x->qpos += n;
	}
	if (x->qpos == x->qend) {
		x->qpos = x->qend = 0;
		if (x->close_stdin)
			stdin_shut(x);
	}
}

static int stdin_queue(struct exec *x, const uint8_t *p, size_t n)
{
	if (x->qpos == x->qend) {
		size_t w = stdin_write(x, p, n);
		p += w;
		n -= w;
	}
	if (!n)
		return 0;
	if (x->qend + n > x->qcap && x->qpos) {
		memmove(x->q, x->q + x->qpos, x->qend - x->qpos);
		x->qend -= x->qpos;
		x->qpos = 0;
	}
	if (x->qend + n > x->qcap) {
		size_t cap = x->qcap ? x->qcap : IO_BUF;
		while (cap < x->qend + n)
			cap *= 2;
		uint8_t *q = realloc(x->q, cap);
		if (!q)
			return -1;
		x->q = q;
		x->qcap = cap;
	}
	memcpy(x->q + x->qend, p, n);
	x->qend += n;
	return 0;
}

static void deliver_signal(struct exec *x, int sig)
{
	pthread_mutex_lock(&x->lock);
	if (!x->reaped && kill(-x->ch.pid, sig))
		kill(x->ch.pid, sig);
	pthread_mutex_unlock(&x->lock);
}

static int input_event(struct exec *x, struct parser_ev *ev)
{
	struct json_doc d;
	uint8_t eof = 4;

	switch (ev->type) {
	case F_STDIN:
		return x->close_stdin ? 0 : stdin_queue(x, ev->data, ev->len);
	case F_STDIN_CLOSE:
		if (x->tty) {
			struct termios t;
			if (x->ch.in >= 0 && !tcgetattr(x->ch.in, &t) && t.c_cc[VEOF] != _POSIX_VDISABLE)
				eof = t.c_cc[VEOF];
			return stdin_queue(x, &eof, 1);
		}
		x->close_stdin = 1;
		stdin_flush(x);
		return 0;
	case F_RESIZE:
	case F_SIGNAL:
		if (!json_parse(&d, (char *)ev->data, ev->len)) {
			long rows = json_int(json_get(d.root, "rows"), 0, 65535, -1);
			long cols = json_int(json_get(d.root, "cols"), 0, 65535, -1);
			long sig = json_int(json_get(d.root, "signal"), 1, NSIG - 1, -1);
			if (ev->type == F_SIGNAL && sig > 0)
				deliver_signal(x, (int)sig);
			else if (ev->type == F_RESIZE && x->tty && x->ch.in >= 0 && rows >= 0 && cols >= 0)
				child_resize(x->ch.in, (int)rows, (int)cols);
		}
		json_free(&d);
		return 0;
	default:
		return 0;
	}
}

static int host_left(int fd)
{
	struct pollfd p = { fd, POLLIN | POLLRDHUP, 0 };
	return poll(&p, 1, 0) > 0 && p.revents & (POLLHUP | POLLERR | POLLRDHUP);
}

/* Returns when the host has closed the connection or broken the protocol. */
static void input_loop(struct exec *x)
{
	struct conn *c = x->c;
	for (;;) {
		struct parser_ev ev;
		uint8_t *p = c->in + c->pos;
		size_t n = c->end - c->pos;
		int r = 0;
		while (x->qend - x->qpos < STDIN_MAX && (r = frame_next(&c->fp, &p, &n, &ev)) > 0)
			if (input_event(x, &ev))
				return;
		if (r < 0)
			return;
		c->pos = c->end - n;

		int full = x->qend - x->qpos >= STDIN_MAX;
		struct pollfd pfd[2] = {
			{ full ? -1 : c->fd, POLLIN, 0 },
			{ x->qpos < x->qend ? x->ch.in : -1, POLLOUT, 0 },
		};
		if (poll(pfd, 2, full ? 200 : -1) < 0) {
			if (errno != EINTR)
				sleep_ms(10);
			continue;
		}
		if (pfd[1].revents)
			stdin_flush(x);
		if (full) {
			pthread_mutex_lock(&x->lock);
			int done = x->output_done;
			pthread_mutex_unlock(&x->lock);
			if (done)
				stdin_shut(x);
			else if (host_left(c->fd))
				return;
		} else if (pfd[0].revents && !conn_fill(c)) {
			return;
		}
	}
}

/* The command's zombie is kept until this is done, so its process group and
 * session can't be anyone else's. */
static void sweep(struct exec *x)
{
	pid_t pid = x->ch.pid;
	uint64_t end = now_ns() + HUP_GRACE_MS * 1000000ull;
	kill(-pid, SIGHUP);
	kill(-pid, SIGCONT);
	while (session_signal(pid, 0) && now_ns() < end)
		sleep_ms(10);
	for (int i = 0; i < 100 && session_signal(pid, SIGKILL); i++)
		sleep_ms(10);
}

static void *input_thread(void *arg)
{
	struct exec *x = arg;
	errno = 0;
	input_loop(x);
	int e = errno;
	stdin_shut(x);
	pthread_mutex_lock(&x->lock);
	x->gone = !x->reaped;
	pthread_mutex_unlock(&x->lock);
	if (x->gone) {
		agent_log("exec: process %d ends, the host left: %s", (int)x->ch.pid, e ? strerror(e) : "end of the connection");
		sweep(x);
	}
	pthread_mutex_lock(&x->lock);
	x->swept = 1;
	pthread_cond_broadcast(&x->cond);
	/* The output may be stuck on a host that has stopped reading. */
	uint64_t deadline = now_ns() + STUCK_MS * 1000000ull;
	while (!x->output_done && now_ns() < deadline)
		cond_wait_until(x, deadline);
	if (!x->output_done)
		shutdown(x->c->fd, SHUT_RDWR);
	x->input_done = 1;
	pthread_cond_broadcast(&x->cond);
	pthread_mutex_unlock(&x->lock);
	return NULL;
}

/* --- output: command to host --- */

struct out {
	uint8_t *buf;
	size_t used;
	size_t open;	/* offset of the last frame if more can be added to it, else SIZE_MAX */
};

static int out_frame(struct out *o, int type, const void *data, size_t len)
{
	if (o->used + FRAME_HDR + len > IO_BUF)
		return -1;
	o->buf[o->used] = (uint8_t)type;
	put_be32(o->buf + o->used + 1, (uint32_t)len);
	memcpy(o->buf + o->used + FRAME_HDR, data, len);
	o->used += FRAME_HDR + len;
	o->open = SIZE_MAX;
	return 0;
}

static void out_flush(struct exec *x, struct out *o)
{
	if (o->used && !x->c->dead && conn_write(x->c, o->buf, o->used))
		shutdown(x->c->fd, SHUT_RDWR);
	o->used = 0;
	o->open = SIZE_MAX;
}

/* Reads what is there now; closes *fd at its end. Returns whether it read anything. */
static int drain(struct exec *x, struct out *o, int *fd, int type)
{
	int any = 0;
	while (*fd >= 0) {
		int extend = o->open != SIZE_MAX && o->buf[o->open] == type;
		size_t at = o->used + (extend ? 0 : FRAME_HDR);
		if (at + 512 > IO_BUF) {
			out_flush(x, o);
			continue;
		}
		ssize_t r = read(*fd, o->buf + at, IO_BUF - at);
		if (r < 0 && errno == EINTR)
			continue;
		if (r < 0 && errno == EAGAIN)
			break;
		if (r <= 0) {
			close(*fd);
			*fd = -1;
			break;
		}
		any = 1;
		if (!extend) {
			o->open = o->used;
			o->buf[o->open] = (uint8_t)type;
			o->used = at;
		}
		o->used += (size_t)r;
		put_be32(o->buf + o->open + 1, (uint32_t)(o->used - o->open - FRAME_HDR));
		if (IO_BUF - o->used < 512)
			break;
	}
	return any;
}

static void output_loop(struct exec *x, struct out *o)
{
	struct child *ch = &x->ch;
	uint64_t quiet = 0, end = 0;

	for (;;) {
		if (ch->exited && ch->out < 0 && ch->err < 0)
			return;
		int timeout = -1;
		if (ch->exited) {
			uint64_t now = now_ns(), until = quiet < end ? quiet : end;
			if (until && now >= until)
				return;
			timeout = until ? (int)((until - now) / 1000000) + 1 : 0;
		} else if (o->used) {
			/* All output is closed, so the exit is likely microseconds
			 * away: send it along with the last of the output. */
			timeout = 1;
		}
		struct pollfd p[3] = {
			{ ch->out, POLLIN, 0 }, { ch->err, POLLIN, 0 }, { ch->exited ? -1 : ch->exitfd, POLLIN, 0 },
		};
		int r = poll(p, 3, timeout);
		if (r < 0) {
			if (errno != EINTR)
				sleep_ms(10);
			continue;
		}
		if (r == 0 && !ch->exited)
			out_flush(x, o);
		int first = 0;
		if (p[2].revents)
			ch->exited = first = 1;
		else if (ch->exited && !end)
			first = 1;
		int any = 0;
		if (first || p[1].revents)
			any |= drain(x, o, &ch->err, F_STDERR);
		if (first || p[0].revents)
			any |= drain(x, o, &ch->out, F_STDOUT);
		if (ch->exited) {
			uint64_t now = now_ns();
			if (first)
				end = now + DRAIN_MAX_MS * 1000000ull;
			if (first || any)
				quiet = now + DRAIN_QUIET_MS * 1000000ull;
			pthread_mutex_lock(&x->lock);
			int gone = x->gone;
			pthread_mutex_unlock(&x->lock);
			if (gone || x->c->dead)
				return;
		}
		if (ch->out >= 0 || ch->err >= 0)
			out_flush(x, o);
	}
}

/* Process 1's helpers put off what isn't needed for the first command until this file is there (pid1.c). */
static void first_command_done(void)
{
#ifdef __APPLE__
	static int done;
	if (!__atomic_exchange_n(&done, 1, __ATOMIC_RELAXED))
		close(open(FIRST_COMMAND, O_WRONLY | O_CREAT | O_CLOEXEC, 0644));
#endif
}

static int wait_status(pid_t pid)
{
	int st;
	while (waitpid(pid, &st, 0) < 0)
		if (errno != EINTR)
			return -1;
	first_command_done();
	return WIFSIGNALED(st) ? 128 + WTERMSIG(st) : WEXITSTATUS(st);
}

static void run(struct exec *x, struct out *o)
{
	pthread_t input;
	int status;

	if (start_thread(&input, input_thread, x)) {
		agent_log("exec: no thread for its input");
		x->c->dead = 1;
		sweep(x);
		wait_status(x->ch.pid);
		return;
	}
	output_loop(x, o);

	pthread_mutex_lock(&x->lock);
	while (x->gone && !x->swept)
		pthread_cond_wait(&x->cond, &x->lock);
	status = wait_status(x->ch.pid);
	x->reaped = 1;
	pthread_mutex_unlock(&x->lock);

	char b[64];
	int n = snprintf(b, sizeof(b), "{\"status\":%d}", status);
	if (out_frame(o, F_EXIT, b, (size_t)n)) {
		out_flush(x, o);
		out_frame(o, F_EXIT, b, (size_t)n);
	}
	out_flush(x, o);
	pthread_mutex_lock(&x->lock);
	x->output_done = 1;
	pthread_cond_broadcast(&x->cond);
	pthread_mutex_unlock(&x->lock);
	if (x->ch.out >= 0)
		close(x->ch.out);
	if (x->ch.err >= 0)
		close(x->ch.err);
	x->ch.out = x->ch.err = -1;

	/* See linger(): the host closes first. On a mux link there is nothing to
	 * wait for, and the end of the stream has to be reported. */
	shutdown(x->c->fd, x->c->mux ? SHUT_RDWR : SHUT_WR);
	uint64_t deadline = now_ns() + LINGER_MS * 1000000ull;
	pthread_mutex_lock(&x->lock);
	while (!x->input_done && now_ns() < deadline)
		cond_wait_until(x, deadline);
	pthread_mutex_unlock(&x->lock);
	shutdown(x->c->fd, SHUT_RDWR);
	pthread_join(input, NULL);
	x->c->dead = 1;
}

/* --- starting --- */

static char *format(const char *a, const char *sep, const char *b)
{
	size_t n = strlen(a) + strlen(sep) + strlen(b) + 1;
	char *s = malloc(n);
	if (s)
		snprintf(s, n, "%s%s%s", a, sep, b);
	return s;
}

static void free_list(char **v)
{
	for (char **p = v; p && *p; p++)
		free(*p);
	free(v);
}

static char **build_argv(const struct json *a, const struct account *acct)
{
	size_t n = 0;
	for (struct json *v = a ? a->child : NULL; v; v = v->next)
		n++;
	char **argv = calloc(n + 2, sizeof(*argv));
	if (!argv)
		return NULL;
	if (!n) {
		const char *base = strrchr(acct->shell, '/');
		argv[0] = format("-", "", base ? base + 1 : acct->shell);
		return argv;
	}
	n = 0;
	for (struct json *v = a->child; v; v = v->next) {
		const char *s = json_string(v);
		if (!s || !(argv[n++] = strdup(s))) {
			free_list(argv);
			return NULL;
		}
	}
	return argv;
}

static int env_set(char **env, size_t *n, const char *key, const char *value)
{
	size_t klen = strlen(key);
	char *s = format(key, "=", value);
	if (!s)
		return -1;
	for (size_t i = 0; i < *n; i++)
		if (!strncmp(env[i], key, klen) && env[i][klen] == '=') {
			free(env[i]);
			env[i] = s;
			return 0;
		}
	env[(*n)++] = s;
	return 0;
}

static char **build_env(const struct json *e, const struct account *acct, int tty)
{
	size_t max = 9, n = 0;
	for (struct json *v = e ? e->child : NULL; v; v = v->next)
		max++;
	char **env = calloc(max, sizeof(*env));
	if (!env)
		return NULL;
	char *path = layers_path("/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin");
	int bad = !path || env_set(env, &n, "HOME", acct->home) | env_set(env, &n, "USER", acct->name) |
		  env_set(env, &n, "LOGNAME", acct->name) | env_set(env, &n, "SHELL", acct->shell) |
		  env_set(env, &n, "PATH", path) |
		  env_set(env, &n, "LANG", "en_US.UTF-8");
	free(path);
	/* Nobody serves settings, so programs read and write the files themselves. launchd gives its jobs the name. */
	if (!getenv("XPC_SERVICE_NAME") || !job_there("com.apple.cfprefsd.xpc.daemon"))
		bad |= env_set(env, &n, "__CFPREFERENCES_AVOID_DAEMON", "1");
	if (tty)
		bad |= env_set(env, &n, "TERM", "xterm-256color");
	for (struct json *v = e ? e->child : NULL; v && !bad; v = v->next) {
		const char *s = json_string(v);
		bad = !s || !*v->key || strchr(v->key, '=') || env_set(env, &n, v->key, s);
	}
	if (bad) {
		free_list(env);
		return NULL;
	}
	return env;
}

static int is_dir(const char *path)
{
	struct stat st;
	return !stat(path, &st) && S_ISDIR(st.st_mode);
}

static char *find_program(const char *name, char **env, const char *cwd)
{
	if (*name == '/')
		return strdup(name);
	if (strchr(name, '/'))
		return format(cwd, "/", name);
	const char *path = "";
	for (; *env; env++)
		if (!strncmp(*env, "PATH=", 5))
			path = *env + 5;
	while (*path) {
		size_t n = strcspn(path, ":");
		char file[1024];
		struct stat st;
		if (*path == '/' && (size_t)snprintf(file, sizeof(file), "%.*s/%s", (int)n, path, name) < sizeof(file) &&
		    !access(file, X_OK) && !stat(file, &st) && S_ISREG(st.st_mode))
			return strdup(file);
		path += n;
		path += *path == ':';
	}
	return NULL;
}

static int is_type(const struct json *v, enum json_type t)
{
	return !v || v->type == JSON_NULL || v->type == t;
}

/* Apple's /bin/sh only starts the shell that a link names, which costs another program's start. */
static char *shell_itself(char *path)
{
	char shell[64];
	ssize_t n = strcmp(path, "/bin/sh") ? -1 : readlink("/private/var/select/sh", shell, sizeof(shell) - 1);
	char *itself = n == 9 && !memcmp(shell, "/bin/bash", 9) ? strdup("/bin/bash") : NULL;
	if (!itself)
		return path;
	free(path);
	return itself;
}

void exec_serve(struct conn *c, struct json *req)
{
	struct exec x = { .c = c, .lock = PTHREAD_MUTEX_INITIALIZER, .cond = PTHREAD_COND_INITIALIZER };
	struct out o = { .open = SIZE_MAX };
	const struct json *args = json_get(req, "argv"), *envs = json_get(req, "env");
	const struct json *juser = json_get(req, "user"), *jcwd = json_get(req, "cwd");
	const char *user = json_string(juser), *cwd = json_string(jcwd);
	struct account acct;
	char **argv = NULL, **env = NULL, *path = NULL;

	if (!is_type(args, JSON_ARRAY) || !is_type(envs, JSON_OBJECT) || (!user && !is_type(juser, JSON_NULL)) ||
	    (!cwd && !is_type(jcwd, JSON_NULL))) {
		conn_sendf(c, F_ERROR, "bad exec request");
		return;
	}
	if (account_find(user, &acct)) {
		conn_sendf(c, F_ERROR, "no such user in guest: %.128s", user);
		return;
	}
	if (agent_layers > 0)
		layers_wait(agent_layers, agent_times.start_ns);
	if (agent_signature && !signature_wait()) {
		conn_sendf(c, F_ERROR, "the signature of macOS's libraries didn't get to the kernel");
		return;
	}
	x.tty = json_true(json_get(req, "tty"));
	argv = build_argv(args, &acct);
	env = build_env(envs, &acct, x.tty);
	if (!argv || !env || !argv[0]) {
		conn_sendf(c, F_ERROR, "bad argv or env in the exec request");
		goto out;
	}
	if (cwd && !is_dir(cwd)) {
		conn_sendf(c, F_ERROR, "no such directory in guest: %.1000s", cwd);
		conn_sendf(c, F_EXIT, "{\"status\":126}");
		goto out;
	}
	if (!cwd)
		cwd = is_dir(acct.home) ? acct.home : "/";
	path = args && args->child ? find_program(argv[0], env, cwd) : strdup(acct.shell);
	if (!path) {
		conn_sendf(c, F_ERROR, "command not found: %.1000s", argv[0]);
		conn_sendf(c, F_EXIT, "{\"status\":127}");
		goto out;
	}
	path = shell_itself(path);

	struct spawn_req r = {
		.path = path, .cwd = cwd, .argv = argv, .envp = env, .acct = &acct, .tty = x.tty,
		.rows = (unsigned short)json_int(json_get(req, "rows"), 1, 65535, 24),
		.cols = (unsigned short)json_int(json_get(req, "cols"), 1, 65535, 80),
	};
	o.buf = buf_get();
	if (!o.buf || child_spawn(&r, &x.ch)) {
		int e = errno;
		conn_sendf(c, F_ERROR, "cannot start %.1000s: %s", path, strerror(e));
		conn_sendf(c, F_EXIT, "{\"status\":%d}", e == ENOENT ? 127 : 126);
		goto out;
	}
	if (json_true(json_get(req, "started")))
		conn_sendf(c, F_RESPONSE, "{\"pid\":%d,\"startedNs\":%llu}", (int)x.ch.pid,
			   (unsigned long long)now_ns());
	run(&x, &o);
	if (x.ch.exitfd >= 0)
		close(x.ch.exitfd);
out:
	free(x.q);
	buf_put(o.buf);
	free(path);
	free_list(argv);
	free_list(env);
}
