/*
 * uvm-agent for guests older than the Swift agent supports. Same protocol
 * (Sources/UVMCore/AgentProtocol.swift) over TCP: one connection per request,
 * frames of 1 byte type, 4 bytes big-endian length, payload.
 * Plain C and libSystem only, so one x86_64 binary runs from Mac OS X 10.6 on.
 */
#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <pwd.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#include <util.h>
#else
#include <pty.h>
#endif

enum { REQUEST = 1, STDIN, STDIN_CLOSE, STDOUT, STDERR, EXIT, RESIZE, ERROR, SIGNAL, RESPONSE };
#define MAX_FRAME (16u * 1024 * 1024)
#define DEFAULT_PATH "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

static time_t started;

struct json {
	enum { J_NULL, J_BOOL, J_NUMBER, J_STRING, J_ARRAY, J_OBJECT } type;
	double number;
	char *string;
	char *key;
	struct json *child, *next;
};

static const char *skip(const char *p)
{
	while (*p && isspace((unsigned char)*p))
		p++;
	return p;
}

static unsigned hex4(const char *p)
{
	unsigned v = 0;
	for (int i = 0; i < 4; i++)
		v = v * 16 + (isdigit((unsigned char)p[i]) ? p[i] - '0' : (tolower((unsigned char)p[i]) - 'a' + 10) & 15);
	return v;
}

static char *put_utf8(char *o, unsigned c)
{
	if (c < 0x80) {
		*o++ = (char)c;
	} else if (c < 0x800) {
		*o++ = (char)(0xC0 | c >> 6);
		*o++ = (char)(0x80 | (c & 63));
	} else if (c < 0x10000) {
		*o++ = (char)(0xE0 | c >> 12);
		*o++ = (char)(0x80 | (c >> 6 & 63));
		*o++ = (char)(0x80 | (c & 63));
	} else {
		*o++ = (char)(0xF0 | c >> 18);
		*o++ = (char)(0x80 | (c >> 12 & 63));
		*o++ = (char)(0x80 | (c >> 6 & 63));
		*o++ = (char)(0x80 | (c & 63));
	}
	return o;
}

static const char *parse_string(const char *p, char **out)
{
	char *o;

	if (*p++ != '"' || (o = *out = malloc(strlen(p) + 1)) == NULL)
		return NULL;
	while (*p && *p != '"') {
		if (*p != '\\') {
			*o++ = *p++;
			continue;
		}
		p++;
		switch (*p) {
		case 'n': *o++ = '\n'; break;
		case 't': *o++ = '\t'; break;
		case 'r': *o++ = '\r'; break;
		case 'b': *o++ = '\b'; break;
		case 'f': *o++ = '\f'; break;
		case 'u': {
			unsigned c;
			if (strlen(p) < 5)
				return NULL;
			c = hex4(p + 1);
			p += 4;
			if (c >= 0xD800 && c < 0xDC00 && p[1] == '\\' && p[2] == 'u' && strlen(p) >= 7) {
				c = 0x10000 + ((c - 0xD800) << 10) + (hex4(p + 3) - 0xDC00);
				p += 6;
			}
			o = put_utf8(o, c);
			break;
		}
		case 0: return NULL;
		default: *o++ = *p;
		}
		p++;
	}
	*o = 0;
	return *p == '"' ? p + 1 : NULL;
}

static const char *parse(const char *p, struct json **out, int depth)
{
	struct json *j = calloc(1, sizeof(*j)), **tail;

	if (j == NULL || depth > 16)
		return NULL;
	*out = j;
	p = skip(p);
	if (*p == '{' || *p == '[') {
		char close = *p == '{' ? '}' : ']';
		j->type = *p == '{' ? J_OBJECT : J_ARRAY;
		tail = &j->child;
		p = skip(p + 1);
		while (*p != close) {
			char *key = NULL;
			if (j->type == J_OBJECT) {
				if ((p = parse_string(p, &key)) == NULL || *(p = skip(p)) != ':')
					return NULL;
				p++;
			}
			if ((p = parse(p, tail, depth + 1)) == NULL)
				return NULL;
			(*tail)->key = key;
			tail = &(*tail)->next;
			p = skip(p);
			if (*p == ',')
				p = skip(p + 1);
			else if (*p != close)
				return NULL;
		}
		return p + 1;
	}
	if (*p == '"') {
		j->type = J_STRING;
		return parse_string(p, &j->string);
	}
	if (strncmp(p, "true", 4) == 0 || strncmp(p, "false", 5) == 0) {
		j->type = J_BOOL;
		j->number = *p == 't';
		return p + (*p == 't' ? 4 : 5);
	}
	if (strncmp(p, "null", 4) == 0)
		return p + 4;
	{
		char *end;
		j->type = J_NUMBER;
		j->number = strtod(p, &end);
		return end == p ? NULL : end;
	}
}

static struct json *get(struct json *o, const char *key)
{
	for (struct json *c = o ? o->child : NULL; c; c = c->next)
		if (c->key && strcmp(c->key, key) == 0 && c->type != J_NULL)
			return c;
	return NULL;
}

static const char *get_string(struct json *o, const char *key)
{
	struct json *j = get(o, key);
	return j && j->type == J_STRING ? j->string : NULL;
}

static double get_number(struct json *o, const char *key, double other)
{
	struct json *j = get(o, key);
	return j ? j->number : other;
}

static int write_all(int fd, const void *buf, size_t n)
{
	const char *p = buf;
	while (n > 0) {
		ssize_t w = write(fd, p, n);
		if (w < 0 && errno == EINTR)
			continue;
		if (w <= 0)
			return -1;
		p += w;
		n -= (size_t)w;
	}
	return 0;
}

static int read_all(int fd, void *buf, size_t n)
{
	char *p = buf;
	while (n > 0) {
		ssize_t r = read(fd, p, n);
		if (r < 0 && errno == EINTR)
			continue;
		if (r <= 0)
			return -1;
		p += r;
		n -= (size_t)r;
	}
	return 0;
}

static int send_frame(int fd, uint8_t type, const void *data, size_t n)
{
	uint8_t head[5] = { type, (uint8_t)(n >> 24), (uint8_t)(n >> 16), (uint8_t)(n >> 8), (uint8_t)n };
	return write_all(fd, head, 5) || (n && write_all(fd, data, n)) ? -1 : 0;
}

/* The payload gets a trailing NUL. Returns the type, or -1 at the end. */
static int read_frame(int fd, char **data, size_t *n)
{
	uint8_t h[5];

	if (read_all(fd, h, 5))
		return -1;
	*n = (size_t)h[1] << 24 | (size_t)h[2] << 16 | (size_t)h[3] << 8 | h[4];
	if (*n > MAX_FRAME || (*data = malloc(*n + 1)) == NULL || read_all(fd, *data, *n))
		return -1;
	(*data)[*n] = 0;
	return h[0];
}

static void fail(int fd, const char *what, const char *detail)
{
	char msg[1024];
	snprintf(msg, sizeof(msg), "%s%s", what, detail);
	send_frame(fd, ERROR, msg, strlen(msg));
}

static void send_exit(int fd, int status)
{
	char msg[64];
	send_frame(fd, EXIT, msg, (size_t)snprintf(msg, sizeof(msg), "{\"status\":%d}", status));
}

static void os_version(char *buf, size_t n)
{
	FILE *f = fopen("/System/Library/CoreServices/SystemVersion.plist", "r");
	char line[256], *a, *b;
	int next = 0;

	snprintf(buf, n, "unknown");
	while (f && fgets(line, sizeof(line), f)) {
		if (next && (a = strstr(line, "<string>")) && (b = strstr(a, "</string>"))) {
			*b = 0;
			snprintf(buf, n, "%s", a + 8);
			break;
		}
		next = strstr(line, "<key>ProductVersion</key>") != NULL;
	}
	if (f)
		fclose(f);
}

static void ping(int fd)
{
	char msg[1024], host[256] = "", version[64];
	double boot = 0;

	gethostname(host, sizeof(host) - 1);
	for (char *p = host; *p; p++)
		if (*p == '"' || *p == '\\' || (unsigned char)*p < 32)
			*p = '-';
	os_version(version, sizeof(version));
#ifdef __APPLE__
	struct timeval tv;
	size_t size = sizeof(tv);
	if (sysctlbyname("kern.boottime", &tv, &size, NULL, 0) == 0)
		boot = (double)tv.tv_sec + tv.tv_usec / 1e6;
#endif
	snprintf(msg, sizeof(msg),
	    "{\"version\":1,\"osVersion\":\"%s\",\"hostname\":\"%s\",\"kernelBootTime\":%.6f,\"agentStartTime\":%ld}",
	    version, host, boot, (long)started);
	send_frame(fd, RESPONSE, msg, strlen(msg));
}

static char *env_value(char **env, const char *key)
{
	size_t n = strlen(key);
	for (; *env; env++)
		if (strncmp(*env, key, n) == 0 && (*env)[n] == '=')
			return *env + n + 1;
	return NULL;
}

static void set_env(char **env, int *count, const char *key, const char *value)
{
	size_t n = strlen(key);
	char *s = malloc(n + strlen(value) + 2);
	int i;

	if (s == NULL)
		return;
	sprintf(s, "%s=%s", key, value);
	for (i = 0; i < *count; i++)
		if (strncmp(env[i], s, n + 1) == 0)
			break;
	env[i] = s;
	if (i == *count)
		env[++*count] = NULL;
}

static char *find(const char *name, const char *path)
{
	char *dirs, *d, *full;

	if (strchr(name, '/'))
		return strdup(name);
	dirs = strdup(path);
	for (d = strtok(dirs, ":"); d; d = strtok(NULL, ":")) {
		full = malloc(strlen(d) + strlen(name) + 2);
		sprintf(full, "%s/%s", d, name);
		if (access(full, X_OK) == 0)
			return full;
		free(full);
	}
	return NULL;
}

static void child(const char *path, char **argv, char **env, const char *cwd, struct passwd *pw)
{
	if (getuid() == 0 && pw->pw_uid != 0 &&
	    (initgroups(pw->pw_name, (int)pw->pw_gid) || setgid(pw->pw_gid) || setuid(pw->pw_uid)))
		_exit(126);
	if (chdir(cwd) && chdir("/"))
		_exit(126);
	for (int fd = 3; fd < 256; fd++)
		close(fd);
	signal(SIGPIPE, SIG_DFL);
	signal(SIGCHLD, SIG_DFL);
	execve(path, argv, env);
	fprintf(stderr, "uvm-agent: cannot run %s: %s\n", path, strerror(errno));
	_exit(errno == ENOENT ? 127 : 126);
}

struct input {
	int host, to_child, tty;
	pid_t pid;
};

/* A thread of its own: a command that isn't reading must not stop its output. */
static void *from_host(void *arg)
{
	struct input *in = arg;

	for (;;) {
		struct json *j = NULL;
		char *data = NULL;
		size_t n = 0;

		switch (read_frame(in->host, &data, &n)) {
		case STDIN:
			if (in->to_child >= 0)
				write_all(in->to_child, data, n);
			break;
		case STDIN_CLOSE:
			if (in->tty) {
				write_all(in->to_child, "\004", 1);
			} else if (in->to_child >= 0) {
				close(in->to_child);
				in->to_child = -1;
			}
			break;
		case RESIZE:
			if (in->tty && parse(data, &j, 0)) {
				struct winsize ws = { (unsigned short)get_number(j, "rows", 24), (unsigned short)get_number(j, "cols", 80), 0, 0 };
				ioctl(in->to_child, TIOCSWINSZ, &ws);
				kill(-in->pid, SIGWINCH);
			}
			break;
		case SIGNAL:
			if (parse(data, &j, 0)) {
				int s = (int)get_number(j, "signal", SIGTERM);
				if (kill(-in->pid, s))
					kill(in->pid, s);
			}
			break;
		case -1:
			kill(-in->pid, SIGHUP);
			return NULL;
		}
		free(data);
	}
}

static int count(struct json *j)
{
	int n = 0;
	for (struct json *c = j ? j->child : NULL; c; c = c->next)
		n++;
	return n;
}

static void run(int fd, struct json *req)
{
	const char *user = get_string(req, "user"), *cwd = get_string(req, "cwd");
	struct json *args = get(req, "argv"), *extra = get(req, "env");
	int tty = get_number(req, "tty", 0) != 0, nargs = count(args), nenv = 0;
	char **argv = calloc((size_t)nargs + 2, sizeof(*argv)), **env = calloc((size_t)count(extra) + 16, sizeof(*env));
	int in[2] = { -1, -1 }, out[2] = { -1, -1 }, err[2] = { -1, -1 }, status = 0;
	struct passwd *pw = getpwnam(user ? user : "root");
	const char *shell;
	char *path, buf[65536];
	pid_t pid;

	if (pw == NULL) {
		fail(fd, "no such user in guest: ", user ? user : "root");
		return;
	}
	shell = pw->pw_shell && *pw->pw_shell ? pw->pw_shell : "/bin/sh";
	set_env(env, &nenv, "HOME", pw->pw_dir);
	set_env(env, &nenv, "USER", pw->pw_name);
	set_env(env, &nenv, "LOGNAME", pw->pw_name);
	set_env(env, &nenv, "SHELL", shell);
	set_env(env, &nenv, "PATH", DEFAULT_PATH);
	set_env(env, &nenv, "LANG", "en_US.UTF-8");
	if (tty)
		set_env(env, &nenv, "TERM", "xterm-color");
	for (struct json *c = extra ? extra->child : NULL; c; c = c->next)
		if (c->type == J_STRING)
			set_env(env, &nenv, c->key, c->string);

	if (nargs == 0) {
		const char *base = strrchr(shell, '/');
		path = strdup(shell);
		argv[0] = malloc(strlen(shell) + 2);
		sprintf(argv[0], "-%s", base ? base + 1 : shell);
	} else {
		int i = 0;
		for (struct json *c = args->child; c; c = c->next)
			argv[i++] = c->type == J_STRING ? c->string : "";
		if ((path = find(argv[0], env_value(env, "PATH"))) == NULL) {
			fail(fd, "command not found: ", argv[0]);
			send_exit(fd, 127);
			return;
		}
	}
	if (cwd == NULL)
		cwd = pw->pw_dir;

	if (tty) {
		struct winsize ws = { (unsigned short)get_number(req, "rows", 24), (unsigned short)get_number(req, "cols", 80), 0, 0 };
		pid = forkpty(&out[0], NULL, NULL, &ws);
		if (pid == 0)
			child(path, argv, env, cwd, pw);
		in[1] = out[0];
	} else {
		if (pipe(in) || pipe(out) || pipe(err)) {
			fail(fd, "cannot make pipes: ", strerror(errno));
			return;
		}
		pid = fork();
		if (pid == 0) {
			setsid();
			dup2(in[0], 0);
			dup2(out[1], 1);
			dup2(err[1], 2);
			child(path, argv, env, cwd, pw);
		}
		close(in[0]);
		close(out[1]);
		close(err[1]);
	}
	if (pid < 0) {
		fail(fd, "cannot start: ", strerror(errno));
		send_exit(fd, 126);
		return;
	}

	struct input input = { fd, in[1], tty, pid };
	pthread_t thread;
	pthread_create(&thread, NULL, from_host, &input);

	int exited = 0;
	time_t deadline = 0;
	while (out[0] >= 0 || err[0] >= 0 || !exited) {
		struct pollfd p[2] = { { out[0], POLLIN, 0 }, { err[0], POLLIN, 0 } };
		int n = poll(p, 2, 100);

		if (!exited && waitpid(pid, &status, WNOHANG) == pid) {
			exited = 1;
			deadline = time(NULL) + 5;
		}
		if (n < 0 && errno != EINTR)
			break;
		/* a background child may keep the pipes open after the command ends */
		if (exited && time(NULL) > deadline)
			break;
		if (n <= 0)
			continue;
		for (int i = 0; i < 2; i++) {
			int *from = i == 0 ? out : err;
			if (from[0] < 0 || !p[i].revents)
				continue;
			ssize_t r = read(from[0], buf, sizeof(buf));
			if (r > 0) {
				send_frame(fd, i == 0 ? STDOUT : STDERR, buf, (size_t)r);
			} else if (r == 0 || errno != EINTR) {
				if (!tty)
					close(from[0]);
				from[0] = -1;
			}
		}
	}
	if (!exited)
		waitpid(pid, &status, 0);
	send_exit(fd, WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status));
}

static void serve(int fd)
{
	struct json *req = NULL;
	char *data = NULL;
	const char *op;
	size_t n;

	if (read_frame(fd, &data, &n) != REQUEST || parse(data, &req, 0) == NULL || (op = get_string(req, "op")) == NULL) {
		fail(fd, "expected a request frame", "");
	} else if (strcmp(op, "ping") == 0) {
		ping(fd);
	} else if (strcmp(op, "exec") == 0) {
		run(fd, req);
	} else if (strcmp(op, "shutdown") == 0) {
		send_frame(fd, RESPONSE, "{}", 2);
		execl("/sbin/shutdown", "shutdown", "-h", "now", (char *)NULL);
	} else {
		fail(fd, "unknown request: ", op);
	}
	shutdown(fd, SHUT_WR);
}

int main(int argc, char **argv)
{
	struct sockaddr_in addr;
	int port = 7070, one = 1, l;

	for (int i = 1; i < argc; i++) {
		if (strcmp(argv[i], "--port") == 0 && i + 1 < argc) {
			port = atoi(argv[++i]);
		} else if (strcmp(argv[i], "--version") == 0) {
			puts("uvm-agent protocol 1");
			return 0;
		} else if (strcmp(argv[i], "--tcp") != 0) {
			fprintf(stderr, "usage: uvm-agent [--port N] [--version]\n");
			return 2;
		}
	}
	started = time(NULL);
	signal(SIGPIPE, SIG_IGN);
	memset(&addr, 0, sizeof(addr));
	addr.sin_family = AF_INET;
	addr.sin_port = htons((uint16_t)port);
	addr.sin_addr.s_addr = htonl(INADDR_ANY);
	l = socket(AF_INET, SOCK_STREAM, 0);
	setsockopt(l, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
	if (l < 0 || bind(l, (struct sockaddr *)&addr, sizeof(addr)) || listen(l, 16)) {
		fprintf(stderr, "uvm-agent: cannot listen on TCP port %d: %s\n", port, strerror(errno));
		return 1;
	}
	fprintf(stderr, "uvm-agent: listening on TCP port %d\n", port);
	for (;;) {
		int fd = accept(l, NULL, NULL);
		while (waitpid(-1, NULL, WNOHANG) > 0)
			;
		if (fd < 0) {
			if (errno != EINTR)
				sleep(1);
			continue;
		}
		if (fork() == 0) {
			close(l);
			serve(fd);
			_exit(0);
		}
		close(fd);
	}
}
