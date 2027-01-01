/*
 * agent make DIR              a new DIR/line.img, the disk that carries the agent's stream, before the VM starts
 * agent run DIR SECONDS FILE  waits for the agent of the guest on DIR/line.img, runs FILE's commands in the guest, one to a line, one after the other,
 *                             and asks the guest to stop. Every line of output has its time in ms since this program's start.
 *                             0 if every command ended with 0 and the guest took the last request.
 */
#include <sys/wait.h>
#include "../../vmm/tools/uvm-line.h"

enum { STDOUT = 4, STDERR, EXIT, ERROR = 8 };

static double began, limit;

static double
ms(void)
{
	return ((line_now() - began) * 1000);
}

static void
say(const char *what, const char *text, size_t n)
{
	printf("%7.0f %s%s%.*s\n", ms(), what, *what != '\0' ? " " : "", (int)n, text);
	fflush(stdout);
}

/* 0 once FD has something to read. */
static int
in_time(int fd)
{
	struct pollfd p = {.fd = fd, .events = POLLIN};
	double left = limit - line_now();

	return (left > 0 && poll(&p, 1, (int)(left * 1000)) > 0 ? 0 : -1);
}

static int
whole(int fd, void *to, size_t n)
{
	for (size_t at = 0; at < n;) {
		ssize_t r = in_time(fd) == 0 ? read(fd, (char *)to + at, n - at) : 0;

		if (r <= 0)
			return (-1);
		at += (size_t)r;
	}
	return (0);
}

static int
ask(const char *dir, const char *request)
{
	struct sockaddr_un a;
	uint8_t head[5] = {MUX_REQUEST};
	int fd = socket(AF_UNIX, SOCK_STREAM, 0);

	put32(head + 1, (uint32_t)strlen(request));
	if (fd < 0 || line_address(&a, dir, "connect") != 0 || connect(fd, (struct sockaddr *)&a, sizeof(a)) != 0 ||
	    dprintf(fd, "%08x.%08x\n", 3, AGENT_PORT) != 18 || write(fd, head, sizeof(head)) != sizeof(head) ||
	    write(fd, request, strlen(request)) != (ssize_t)strlen(request)) {
		perror("agent: the line");
		return (-1);
	}
	return (fd);
}

/* The status of COMMAND in the guest, or -1. */
static int
command(const char *dir, const char *text)
{
	static char request[8192], b[MUX_PAYLOAD + 1], line[1024];
	size_t n, had = 0;
	uint8_t head[5];
	int fd, status = -1;

	n = (size_t)snprintf(request, sizeof(request), "{\"op\":\"exec\",\"env\":{},\"tty\":false,\"argv\":[\"/bin/sh\",\"-c\",\"");
	for (const char *p = text; *p != '\0' && n < sizeof(request) - 8; p++) {
		if (*p == '"' || *p == '\\')
			request[n++] = '\\';
		request[n++] = *p;
	}
	snprintf(request + n, sizeof(request) - n, "\"]}");
	if ((fd = ask(dir, request)) < 0)
		return (-1);
	while (whole(fd, head, sizeof(head)) == 0 && (n = get32(head + 1)) <= MUX_PAYLOAD && whole(fd, b, n) == 0) {
		b[n] = '\0';
		if (head[0] == EXIT) {
			sscanf(b, "{\"status\":%d", &status);
			break;
		}
		if (head[0] == ERROR)
			say("the agent says", b, n);
		if (head[0] != STDOUT && head[0] != STDERR)
			continue;
		for (size_t i = 0; i < n; i++) {
			if (b[i] != '\n' && had < sizeof(line))
				line[had++] = b[i];
			if (b[i] == '\n') {
				say("", line, had);
				had = 0;
			}
		}
	}
	if (had != 0)
		say("", line, had);
	close(fd);
	return (status);
}

static int
run(const char *dir, const char *file)
{
	static char hello[600], line[4096];
	struct sockaddr_un a;
	ssize_t n;
	FILE *f = fopen(file, "r");
	int fd, listener = socket(AF_UNIX, SOCK_STREAM, 0), failed = 0;
	pid_t server;

	if (f == NULL || line_address(&a, dir, READY_FILE) != 0) {
		perror(file);
		return (2);
	}
	unlink(a.sun_path);
	if (listener < 0 || bind(listener, (struct sockaddr *)&a, sizeof(a)) != 0 || listen(listener, 4) != 0) {
		perror(a.sun_path);
		return (2);
	}
	if ((server = fork()) == 0)
		_exit(line_serve(dir, getppid()));
	if (in_time(listener) != 0) {
		say("AGENT", "no word from the agent", 22);
		kill(server, SIGTERM);
		return (1);
	}
	fd = accept(listener, NULL, NULL);
	n = in_time(fd) == 0 ? read(fd, hello, sizeof(hello) - 1) : 0;
	say("AGENT", "there", 5);
	if (getenv("AGENT_HELLO") != NULL && n > 0)
		say("AGENT", hello, strcspn(hello, "\n"));
	while (fgets(line, sizeof(line), f) != NULL) {
		char end[64];
		int status;

		line[strcspn(line, "\n")] = '\0';
		if (*line == '\0' || *line == '#')
			continue;
		say("$", line, strlen(line));
		status = command(dir, line);
		failed += status != 0;
		snprintf(end, sizeof(end), status < 0 ? "no end" : "%d", status);
		say("STATUS", end, strlen(end));
		if (status < 0)
			break;
	}
	if ((fd = ask(dir, "{\"op\":\"shutdown\",\"argv\":[],\"env\":{}}")) >= 0 && in_time(fd) == 0 && read(fd, hello, 5) == 5 && hello[0] == MUX_RESPONSE)
		say("AGENT", "stops", 5);
	else
		failed++;
	usleep(300000);
	kill(server, SIGTERM);
	waitpid(server, NULL, 0);
	printf("AGENT-END %d failed\n", failed);
	return (failed != 0);
}

int
main(int argc, char **argv)
{
	signal(SIGPIPE, SIG_IGN);
	began = line_now();
	if (argc == 3 && strcmp(argv[1], "make") == 0) {
		mkdir(argv[2], 0700);
		if (line_make(argv[2]) == 0)
			return (0);
		perror(argv[2]);
		return (1);
	}
	if (argc == 5 && strcmp(argv[1], "run") == 0) {
		limit = began + atof(argv[3]);
		return (run(argv[2], argv[4]));
	}
	fprintf(stderr, "agent make DIR | run DIR SECONDS FILE\n");
	return (2);
}
