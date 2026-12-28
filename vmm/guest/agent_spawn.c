#ifdef __APPLE__
#define _DARWIN_C_SOURCE
#else
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#endif
#include "agent_int.h"
#include "uvm.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <pwd.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

#ifdef __APPLE__
#include <libproc.h>
#include <mach/mach.h>
#include <sys/event.h>
#include <sys/proc.h>
#ifndef SYS_initgroups
#define SYS_initgroups 243
#endif
/* syscall and posix_spawn_file_actions_addchdir_np have no substitute in macOS 11. */
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#else
#include <sys/syscall.h>
#endif

/* --- accounts --- */

static int number(const char *s, unsigned long *out)
{
	char *end;
	if (*s < '0' || *s > '9')
		return 0;
	errno = 0;
	*out = strtoul(s, &end, 10);
	return !*end && !errno && *out < 0xffffffffUL;
}

/* master.passwd has three fields more than passwd, before the full name. */
static int find_in_file(const char *file, const char *name, unsigned long uid, struct account *a)
{
	char line[2048];
	int found = 0;
	FILE *f = fopen(file, "re");
	if (!f)
		return 0;
	while (!found && fgets(line, sizeof(line), f)) {
		char *field[10], *s = line;
		unsigned long u, g;
		int n = 0;
		line[strcspn(line, "\n")] = 0;
		if (*line == '#')
			continue;
		while (n < 10 && (field[n] = strsep(&s, ":")))
			n++;
		if (n < 7 || !number(field[2], &u) || !number(field[3], &g))
			continue;
		if (name ? strcmp(field[0], name) : u != uid)
			continue;
		a->uid = (uid_t)u;
		a->gid = (gid_t)g;
		snprintf(a->name, sizeof(a->name), "%s", field[0]);
		snprintf(a->home, sizeof(a->home), "%s", field[n == 10 ? 8 : 5]);
		snprintf(a->shell, sizeof(a->shell), "%s", field[n == 10 ? 9 : 6]);
		found = 1;
	}
	fclose(f);
	return found;
}

static void groups_from_file(struct account *a)
{
	char line[4096];
	FILE *f = fopen("/etc/group", "re");
	a->ngroups = 0;
	a->groups[a->ngroups++] = a->gid;
	while (f && a->ngroups < 16 && fgets(line, sizeof(line), f)) {
		char *s = line, *m;
		line[strcspn(line, "\n")] = 0;
		char *gname = strsep(&s, ":"), *pw = strsep(&s, ":"), *gid = strsep(&s, ":");
		unsigned long g;
		if (!gname || !pw || !gid || !s || !number(gid, &g) || g == a->gid)
			continue;
		while ((m = strsep(&s, ",")))
			if (*a->name && !strcmp(m, a->name)) {
				a->groups[a->ngroups++] = (gid_t)g;
				break;
			}
	}
	if (f)
		fclose(f);
}

/* Without a bootstrap server (no launchd) a lookup through opendirectoryd
 * can't be answered, and may never return. */
static int directory_available(void)
{
#ifdef __APPLE__
	return bootstrap_port != MACH_PORT_NULL;
#else
	return 1;
#endif
}

static int find_in_directory(const char *name, unsigned long uid, struct account *a)
{
	struct passwd pw, *r = NULL;
	char b[4096];
	int err = name ? getpwnam_r(name, &pw, b, sizeof(b), &r) : getpwuid_r((uid_t)uid, &pw, b, sizeof(b), &r);
	if (err || !r)
		return 0;
	a->uid = pw.pw_uid;
	a->gid = pw.pw_gid;
	snprintf(a->name, sizeof(a->name), "%s", pw.pw_name);
	snprintf(a->home, sizeof(a->home), "%s", pw.pw_dir);
	snprintf(a->shell, sizeof(a->shell), "%s", pw.pw_shell);
	return 1;
}

int account_find(const char *user, struct account *a)
{
	char name[128];
	unsigned long uid = 0, gid = 0;
	char *colon = NULL;

	memset(a, 0, sizeof(*a));
	if (user) {
		if (strlen(user) >= sizeof(name))
			return -1;
		strcpy(name, user);
		colon = strchr(name, ':');
		if (colon) {
			*colon++ = 0;
			if (!number(colon, &gid))
				return -1;
		}
	}
	int numeric = user && number(name, &uid);

	if (!user || !*name || !strcmp(name, "root") || (numeric && !uid)) {
		strcpy(a->name, "root");
#ifdef __APPLE__
		strcpy(a->home, "/var/root");
#else
		strcpy(a->home, "/root");
#endif
	} else if (!find_in_file("/etc/master.passwd", numeric ? NULL : name, uid, a) &&
		   !find_in_file("/etc/passwd", numeric ? NULL : name, uid, a) &&
		   !(directory_available() && find_in_directory(numeric ? NULL : name, uid, a))) {
		if (!numeric)
			return -1;
		a->uid = (uid_t)uid;
		a->gid = (gid_t)uid;
		snprintf(a->name, sizeof(a->name), "%lu", uid);
		strcpy(a->home, "/");
	}
	if (colon)
		a->gid = (gid_t)gid;
	if (!*a->shell)
		strcpy(a->shell, "/bin/sh");
	if (!*a->home)
		strcpy(a->home, "/");

	a->change = getuid() == 0 && (a->uid || a->gid);
	if (a->change) {
		int n = 16;
		if (directory_available()) {
#ifdef __APPLE__
			int g[16];
			getgrouplist(a->name, (int)a->gid, g, &n);
			n = n > 16 ? 16 : n;
			for (int i = 0; i < n; i++)
				a->groups[i] = (gid_t)g[i];
			a->member_lookup = 1;
#else
			getgrouplist(a->name, a->gid, a->groups, &n);
			n = n > 16 ? 16 : n;
#endif
			a->ngroups = n;
		} else {
			groups_from_file(a);
		}
	}
	return 0;
}

/* --- terminals --- */

static int open_pty(const struct spawn_req *r, int *master, int *slave)
{
	char name[128];
	int m = posix_openpt(O_RDWR | O_NOCTTY);
	if (m < 0)
		return -1;
	set_cloexec(m);
	int s = -1;
#ifdef __APPLE__
	if (!ioctl(m, TIOCPTYGRANT) && !ioctl(m, TIOCPTYUNLK) && !ioctl(m, TIOCPTYGNAME, name))
#else
	if (!grantpt(m) && !unlockpt(m) && !ptsname_r(m, name, sizeof(name)))
#endif
		s = open(name, O_RDWR | O_NOCTTY | O_CLOEXEC);
	if (s < 0) {
		int e = errno;
		close(m);
		errno = e;
		return -1;
	}
	struct winsize ws = { .ws_row = r->rows, .ws_col = r->cols };
	ioctl(s, TIOCSWINSZ, &ws);
#ifdef IUTF8
	struct termios t;
	if (!tcgetattr(s, &t)) {
		t.c_iflag |= IUTF8;
		tcsetattr(s, TCSANOW, &t);
	}
#endif
	if (r->acct->change && fchown(s, r->acct->uid, (gid_t)-1))
		agent_log("chown %s: %s", name, strerror(errno));
	*master = m;
	*slave = s;
	return 0;
}

void child_resize(int master, int rows, int cols)
{
	struct winsize ws = { .ws_row = (unsigned short)rows, .ws_col = (unsigned short)cols };
	ioctl(master, TIOCSWINSZ, &ws);
}

/* --- starting --- */

static int make_pipe(int p[2])
{
#ifdef __APPLE__
	/* Not atomic, but children only ever get the descriptors listed for them. */
	if (pipe(p))
		return -1;
	set_cloexec(p[0]);
	set_cloexec(p[1]);
	return 0;
#else
	return pipe2(p, O_CLOEXEC);
#endif
}

int agent_fixed;
#ifdef __APPLE__
/* What debuggers ask for: the program and all that it starts get the addresses in their files, not ones drawn anew for each start. */
#define FIXED_ADDRESSES 0x0100

static void exec_fixed(const struct spawn_req *r)
{
	posix_spawnattr_t at;
	if (!(errno = posix_spawnattr_init(&at)) && !(errno = posix_spawnattr_setflags(&at, POSIX_SPAWN_SETEXEC | FIXED_ADDRESSES)))
		errno = posix_spawn(NULL, r->path, NULL, &at, r->argv, r->envp);
}
#endif

#if !UVM_OLD
/* posix_spawn doesn't copy our address space, which counts for more on macOS
 * and in a VM; it can't change user or, on XNU (which handles SETSID after the
 * file actions), take a controlling terminal. */
static int spawn_direct(const struct spawn_req *r, const int fds[3], pid_t *pid)
{
	posix_spawn_file_actions_t fa;
	posix_spawnattr_t at;
	sigset_t none, all;
	short flags = POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSID;
	int err;

	if ((err = posix_spawn_file_actions_init(&fa)))
		return err;
	if ((err = posix_spawnattr_init(&at))) {
		posix_spawn_file_actions_destroy(&fa);
		return err;
	}
#ifdef __APPLE__
	flags |= POSIX_SPAWN_CLOEXEC_DEFAULT | (agent_fixed ? FIXED_ADDRESSES : 0);
#endif
	sigemptyset(&none);
	sigfillset(&all);
	posix_spawnattr_setsigmask(&at, &none);
	posix_spawnattr_setsigdefault(&at, &all);
	posix_spawnattr_setflags(&at, flags);
	for (int i = 0; i < 3 && !err; i++)
		err = posix_spawn_file_actions_adddup2(&fa, fds[i], i);
	if (!err)
		err = posix_spawn_file_actions_addchdir_np(&fa, r->cwd);
	if (!err)
		err = posix_spawn(pid, r->path, &fa, &at, r->argv, r->envp);
	posix_spawnattr_destroy(&at);
	posix_spawn_file_actions_destroy(&fa);
	return err;
}
#endif

static void in_child(const struct spawn_req *r, const int fds[3], int report, int maxfd)
{
	const struct account *a = r->acct;
	struct sigaction dfl = { .sa_handler = SIG_DFL };
	sigset_t none;

	setsid();
	if (r->tty && ioctl(fds[0], TIOCSCTTY, 0) < 0)
		goto fail;
	for (int i = 0; i < 3; i++)
		if (dup2(fds[i], i) < 0)
			goto fail;
#ifdef __APPLE__
	for (int i = 3; i < maxfd; i++)
		if (i != report)
			close(i);
#else
	(void)maxfd;
#endif
	if (a->change) {
#ifdef __APPLE__
		int err = a->member_lookup ? syscall(SYS_initgroups, (long)a->ngroups, a->groups, (long)a->uid)
					   : setgroups(a->ngroups, a->groups);
#else
		int err = setgroups((size_t)a->ngroups, a->groups);
#endif
		if (err || setgid(a->gid) || setuid(a->uid))
			goto fail;
	}
	if (chdir(r->cwd))
		goto fail;
	for (int s = 1; s < NSIG; s++)
		sigaction(s, &dfl, NULL);
	sigemptyset(&none);
	sigprocmask(SIG_SETMASK, &none, NULL);
#ifdef __APPLE__
	if (agent_fixed)
		exec_fixed(r);
	else
#endif
	execve(r->path, r->argv, r->envp);
fail:;
	int e = errno;
	while (write(report, &e, sizeof(e)) < 0 && errno == EINTR)
		;
	_exit(127);
}

static int spawn_forked(const struct spawn_req *r, const int fds[3], pid_t *pid)
{
	int report[2], e = 0;
	ssize_t n;
	if (make_pipe(report))
		return errno;
	int maxfd = getdtablesize();
	pid_t p = fork();
	if (!p)
		in_child(r, fds, report[1], maxfd);
	if (p < 0)
		e = errno;
	close(report[1]);
	if (p > 0) {
		while ((n = read(report[0], &e, sizeof(e))) < 0 && errno == EINTR)
			;
		if (n > 0)
			while (waitpid(p, NULL, 0) < 0 && errno == EINTR)
				;
		else
			e = 0;
	}
	close(report[0]);
	*pid = p;
	return e;
}

static int watch_exit(pid_t pid, int *already)
{
	*already = 0;
#ifdef __APPLE__
	struct kevent ev;
	int kq = kqueue();
	if (kq < 0)
		return -1;
	set_cloexec(kq);
	EV_SET(&ev, pid, EVFILT_PROC, EV_ADD, NOTE_EXIT, 0, NULL);
	if (kevent(kq, &ev, 1, NULL, 0, NULL) < 0) {
		int e = errno;
		close(kq);
		errno = e;
		/* A process on its way out can't be found any more, though waitpid
		 * may still have to wait a moment for it. */
		*already = e == ESRCH;
		return -1;
	}
	return kq;
#else
	return (int)syscall(SYS_pidfd_open, pid, 0);
#endif
}

int child_spawn(const struct spawn_req *r, struct child *c)
{
	int p[3][2] = { { -1, -1 }, { -1, -1 }, { -1, -1 } }, fds[3], err = 0;

	*c = (struct child){ .pid = -1, .in = -1, .out = -1, .err = -1, .exitfd = -1 };
	if (r->tty) {
		int m, s;
		if (open_pty(r, &m, &s))
			return -1;
		fds[0] = fds[1] = fds[2] = s;
		c->out = m;
		c->in = fcntl(m, F_DUPFD_CLOEXEC, 3);
		if (c->in < 0)
			err = errno;
		p[0][0] = s;
	} else {
		for (int i = 0; i < 3 && !err; i++)
			if (make_pipe(p[i]))
				err = errno;
		c->in = p[0][1];
		c->out = p[1][0];
		c->err = p[2][0];
		fds[0] = p[0][0];
		fds[1] = p[1][1];
		fds[2] = p[2][1];
	}
	if (!err)
#if UVM_OLD	/* macOS 10.15 is the first with a session and a folder of its own for posix_spawn */
		err = spawn_forked(r, fds, &c->pid);
#else
		err = r->tty || r->acct->change ? spawn_forked(r, fds, &c->pid) : spawn_direct(r, fds, &c->pid);
#endif
	if (p[0][0] >= 0)
		close(p[0][0]);
	if (p[1][1] >= 0)
		close(p[1][1]);
	if (p[2][1] >= 0)
		close(p[2][1]);
	if (!err) {
		c->exitfd = watch_exit(c->pid, &c->exited);
		if (c->exitfd < 0 && !c->exited) {
			err = errno;
			kill(-c->pid, SIGKILL);
			kill(c->pid, SIGKILL);
			while (waitpid(c->pid, NULL, 0) < 0 && errno == EINTR)
				;
		}
	}
	if (err) {
		if (c->in >= 0)
			close(c->in);
		if (c->out >= 0)
			close(c->out);
		if (c->err >= 0)
			close(c->err);
		errno = err;
		return -1;
	}
	set_flag(c->in, 1);
	set_flag(c->out, 1);
	if (c->err >= 0)
		set_flag(c->err, 1);
	return 0;
}

/* --- ending --- */

int session_signal(pid_t sid, int sig)
{
	int found = 0;
#ifdef __APPLE__
	int cap = proc_listallpids(NULL, 0) + 64;
	pid_t *pids = calloc((size_t)cap, sizeof(*pids));
	int n = pids ? proc_listallpids(pids, cap * (int)sizeof(*pids)) : 0;
	for (int i = 0; i < n; i++) {
		if (pids[i] <= 1 || getsid(pids[i]) != sid)
			continue;
		struct proc_bsdinfo bi;
		if (proc_pidinfo(pids[i], PROC_PIDTBSDINFO, 0, &bi, sizeof(bi)) == sizeof(bi) &&
		    bi.pbi_status == SZOMB)
			continue;
		found++;
		if (sig)
			kill(pids[i], sig);
	}
	free(pids);
#else
	DIR *d = opendir("/proc");
	struct dirent *e;
	while (d && (e = readdir(d))) {
		char path[64], b[512], *rp, state;
		unsigned long pid;
		int ppid, pgrp, s;
		if (!number(e->d_name, &pid))
			continue;
		snprintf(path, sizeof(path), "/proc/%lu/stat", pid);
		int fd = open(path, O_RDONLY | O_CLOEXEC);
		ssize_t n = fd < 0 ? 0 : read(fd, b, sizeof(b) - 1);
		if (fd >= 0)
			close(fd);
		if (n <= 0)
			continue;
		b[n] = 0;
		rp = strrchr(b, ')');
		if (!rp || sscanf(rp + 1, " %c %d %d %d", &state, &ppid, &pgrp, &s) != 4 || s != sid ||
		    state == 'Z' || state == 'X')
			continue;
		found++;
		if (sig)
			kill((pid_t)pid, sig);
	}
	if (d)
		closedir(d);
#endif
	return found;
}
