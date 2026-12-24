#include "agent_int.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int write_file(int fd, const uint8_t *p, size_t n)
{
	while (n) {
		ssize_t r = write(fd, p, n);
		if (r < 0 && errno == EINTR)
			continue;
		if (r <= 0)
			return -1;
		p += r;
		n -= (size_t)r;
	}
	return 0;
}

/* The file appears under its name only once it is complete. */
void put_serve(struct conn *c, struct json *req)
{
	const char *path = json_string(json_get(req, "path")), *user = json_string(json_get(req, "user"));
	long mode = json_int(json_get(req, "mode"), 0, 07777, 0644);
	char target[PATH_MAX], tmp[PATH_MAX + 16];
	unsigned long long total = 0;
	struct account acct;
	struct parser_ev ev;
	struct stat st;
	int fd = -1, err = 0;

	if (!path || !*path) {
		conn_sendf(c, F_ERROR, "put needs a path");
		return;
	}
	if (user && account_find(user, &acct)) {
		conn_sendf(c, F_ERROR, "no such user in guest: %.128s", user);
		return;
	}
	if (!realpath(path, target) && (size_t)snprintf(target, sizeof(target), "%s", path) >= sizeof(target))
		err = ENAMETOOLONG;
	else if (!stat(target, &st) && !S_ISREG(st.st_mode))
		err = S_ISDIR(st.st_mode) ? EISDIR : EEXIST;
	if (!err) {
		snprintf(tmp, sizeof(tmp), "%s.uvm-XXXXXX", target);
		fd = mkstemp(tmp);
		if (fd < 0)
			err = errno;
	}
	if (fd >= 0) {
		set_cloexec(fd);
		if ((user && fchown(fd, acct.uid, acct.gid)) || fchmod(fd, (mode_t)mode))
			err = errno;
	}
	while (!err && conn_next(c, &ev)) {
		if (ev.type == F_STDIN) {
			if (write_file(fd, ev.data, ev.len))
				err = errno;
			total += ev.len;
			conn_consumed(c, ev.len);
		} else if (ev.type == F_STDIN_CLOSE) {
			int bad = close(fd);
			fd = -1;
			if (bad || rename(tmp, target)) {
				err = errno;
				break;
			}
			conn_sendf(c, F_RESPONSE, "{\"bytes\":%llu}", total);
			return;
		}
	}
	if (err)
		conn_sendf(c, F_ERROR, "cannot write %.1000s: %s", path, strerror(err));
	if (fd >= 0)
		close(fd);
	if (*tmp && (fd >= 0 || err))
		unlink(tmp);
}

void get_serve(struct conn *c, struct json *req)
{
	const char *path = json_string(json_get(req, "path"));
	uint8_t *b = buf_get();
	struct stat st;
	int fd = -1;

	if (!path || !b) {
		conn_sendf(c, F_ERROR, "get needs a path");
		goto out;
	}
	fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOCTTY);
	if (fd < 0 || fstat(fd, &st)) {
		conn_sendf(c, F_ERROR, "cannot read %.1000s: %s", path, strerror(errno));
		goto out;
	}
	if (!S_ISREG(st.st_mode)) {
		conn_sendf(c, F_ERROR, "not a regular file: %.1000s", path);
		goto out;
	}
	conn_sendf(c, F_RESPONSE, "{\"size\":%llu,\"mode\":%u}", (unsigned long long)st.st_size,
		   (unsigned)(st.st_mode & 07777));
	for (;;) {
		ssize_t r = read(fd, b + FRAME_HDR, IO_BUF - FRAME_HDR);
		if (r < 0 && errno == EINTR)
			continue;
		if (r < 0) {
			conn_sendf(c, F_ERROR, "cannot read %.1000s: %s", path, strerror(errno));
			goto out;
		}
		if (r == 0)
			break;
		b[0] = F_STDOUT;
		put_be32(b + 1, (uint32_t)r);
		if (conn_write(c, b, FRAME_HDR + (size_t)r))
			goto out;
	}
	conn_sendf(c, F_EXIT, "{\"status\":0}");
out:
	if (fd >= 0)
		close(fd);
	buf_put(b);
}
