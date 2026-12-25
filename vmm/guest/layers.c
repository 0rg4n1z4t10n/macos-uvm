/* What a layer adds to the system, as its uvm-layer.json says (README.md). The disks service notes it once the
 * layer is mounted; the agent reads the notes for a command's PATH and, under launchd, for the jobs to load. */
#include "uvm.h"
#include "agent_int.h"
#include "json.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifndef LAYERS
#define LAYERS "/private/var/run/uvm-layers"
#endif
#define FILE_MAX 65536
#define WAIT_MS 20000

extern char **environ;

/* A path inside the layer that can stand in PATH and on a line of its own. */
static bool plain(const char *path)
{
	if (!path || !*path || *path == '/' || strlen(path) > 512)
		return false;
	for (const char *p = path; *p; p++)
		if (*p == ':' || (unsigned char)*p < ' ')
			return false;
	for (const char *p = path; p; p = strchr(p, '/') ? strchr(p, '/') + 1 : NULL)
		if (!strncmp(p, "..", 2) && (!p[2] || p[2] == '/'))
			return false;
	return true;
}

static int refuse(const char *mounted, const char *why)
{
	fprintf(stderr, "disks: %s/uvm-layer.json: %s\n", mounted, why);
	return 1;
}

static void put_all(FILE *to, const char *mounted, const char *what, const struct json *list)
{
	for (const struct json *v = list && list->type == JSON_ARRAY ? list->child : NULL; v; v = v->next) {
		if (plain(json_string(v)))
			fprintf(to, "%s %s/%s\n", what, mounted, json_string(v));
		else
			refuse(mounted, "a path has to be inside the layer, without .. and :");
	}
}

/* Reads the layer's description, 0 if there is a usable one, 1 if there is none. */
static int describe(const char *mounted, struct json_doc *doc)
{
	static char text[FILE_MAX + 1];
	char path[1200];
	struct stat st;
	snprintf(path, sizeof path, "%s/uvm-layer.json", mounted);
	int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0)
		return 1;
	ssize_t n = fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_size <= FILE_MAX ? read(fd, text, FILE_MAX) : -1;
	close(fd);
	if (n >= 0 && json_parse(doc, text, (size_t)n) == 0 && doc->root->type == JSON_OBJECT)
		return 0;
	json_free(doc);
	*doc = (struct json_doc){0};
	return -1;
}

/* The folder of the system that the layer wants to stand in for, or NULL. */
const char *layer_place(const char *mounted)
{
	static char place[1024];
	struct json_doc doc = {0};
	struct stat st;
	if (describe(mounted, &doc))
		return NULL;
	const char *want = json_string(json_get(doc.root, "mount"));
	bool good = want && *want == '/' && plain(want + 1) && strlen(want) < sizeof place && lstat(want, &st) == 0 && S_ISDIR(st.st_mode);
	if (good)
		strcpy(place, want);
	else if (want)
		refuse(mounted, "\"mount\" isn't a folder of the system");
	json_free(&doc);
	return good ? place : NULL;
}

/* Layers with a lower "order" come first, then those mounted first. The note exists for every layer, so that they can be counted. */
int layer_found(const char *mounted)
{
	static int number;
	struct json_doc doc = {0};
	char path[1200], done[1200];
	long order = 100;
	int problem = 0;

	mkdir(LAYERS, 0755);
	int found = describe(mounted, &doc);
	if (found < 0)
		problem = refuse(mounted, "not a JSON object of up to 64 KB");
	else if (found == 0)
		order = json_int(json_get(doc.root, "order"), 0, 999, order);
	snprintf(path, sizeof path, LAYERS "/.new");
	FILE *to = fopen(path, "w");
	if (doc.root && strchr(mounted, ':'))
		problem = refuse(mounted, "nothing of a layer with : in its name can go on PATH");
	else if (to && doc.root) {
		put_all(to, mounted, "path", json_get(doc.root, "path"));
		put_all(to, mounted, "service", json_get(doc.root, "services"));
		if (json_true(json_get(doc.root, "libraries")))
			fprintf(to, "libraries %s\n", mounted);
	}
	json_free(&doc);
	if (!to || fclose(to))
		return refuse(mounted, strerror(errno));
	snprintf(done, sizeof done, LAYERS "/%03ld-%03d", order, number++);
	return rename(path, done) ? refuse(mounted, strerror(errno)) : problem;
}

static int noted(const struct dirent *e)
{
	return e->d_name[0] != '.' && e->d_type == DT_REG;
}

/* Calls EACH with the rest of every line that begins with WHAT, in order; returns the number of layers. */
static int read_notes(const char *what, void (*each)(const char *, void *), void *arg)
{
	struct dirent **names = NULL;
	size_t len = what ? strlen(what) : 0;
	int n = scandir(LAYERS, &names, noted, alphasort);
	for (int i = 0; i < n; i++) {
		char path[512], line[2048];
		snprintf(path, sizeof path, LAYERS "/%.255s", names[i]->d_name);
		FILE *f = what ? fopen(path, "r") : NULL;
		while (f && fgets(line, sizeof line, f)) {
			line[strcspn(line, "\n")] = 0;
			if (!strncmp(line, what, len) && line[len] == ' ')
				each(line + len + 1, arg);
		}
		if (f)
			fclose(f);
		free(names[i]);
	}
	free(names);
	return n < 0 ? 0 : n;
}

static void count(const char *rest, void *arg)
{
	(void)rest;
	++*(int *)arg;
}

bool layers_bring_libraries(void)
{
	int n = 0;
	read_notes("libraries", count, &n);
	return n > 0;
}

static void named(const char *path, void *arg)
{
	const char **want = arg;
	if (*want && !strncmp(strrchr(path, '/') ? strrchr(path, '/') + 1 : path, *want, strlen(*want)))
		*want = NULL;
}

/* Whether the system or a layer has a job of launchd's whose file is called LABEL.plist. */
bool job_there(const char *label)
{
	char path[512];
	snprintf(path, sizeof path, "/System/Library/LaunchDaemons/%s.plist", label);
	if (access(path, F_OK) == 0)
		return true;
	const char *want = strrchr(path, '/') + 1;
	read_notes("service", named, &want);
	return !want;
}

/* The limit counts from START, the agent's own, so a layer that never comes holds up only the first commands. */
void layers_wait(int count, uint64_t start)
{
	for (int nap = 2; now_ns() - start < WAIT_MS * 1000000ULL && read_notes(NULL, NULL, NULL) < count;) {
		nap = nap < 20 ? nap * 2 : 20;
		nanosleep(&(struct timespec){0, nap * 1000000L}, NULL);
	}
}

/* Until the kernel has the whole signature of Apple's libraries, it would kill a hardened program that uses a page without
 * a hash, so no command and no launchd starts before. */
bool signature_wait(void)
{
	for (int ms = 0; ms < WAIT_MS; ms += 2) {
		if (access(SIGNED, F_OK) == 0)
			return true;
		nanosleep(&(struct timespec){0, 2000000}, NULL);
	}
	return false;
}

static void add_folder(const char *folder, void *arg)
{
	char **path = arg, *longer = NULL;
	if (asprintf(&longer, "%s%s:", *path ? *path : "", folder) < 0)
		return;
	free(*path);
	*path = longer;
}

/* The layers' folders and what follows them. */
char *layers_path(const char *rest)
{
	char *path = NULL, *all = NULL;
	read_notes("path", add_folder, &path);
	if (asprintf(&all, "%s%s", path ? path : "", rest) < 0)
		all = NULL;
	free(path);
	return all;
}

/* launchd wants its files to be root's, which those of a layer made by a user aren't. */
static void load(const char *plist, void *arg)
{
	static char text[FILE_MAX];
	char copy[1200];
	int from = open(plist, O_RDONLY | O_CLOEXEC), status = -1;
	ssize_t n = from < 0 ? -1 : read(from, text, sizeof text);
	(void)arg;
	snprintf(copy, sizeof copy, LAYERS "/services/%s", strrchr(plist, '/') + 1);
	int to = n < 0 ? -1 : open(copy, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
	bool copied = to >= 0 && write(to, text, (size_t)n) == n;
	if (from >= 0)
		close(from);
	if (to >= 0)
		close(to);
	pid_t pid;
	char *argv[] = {"/bin/launchctl", "bootstrap", "system", copy, NULL};
	if (copied && posix_spawn(&pid, argv[0], NULL, NULL, argv, environ) == 0)
		while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
			;
	fprintf(stderr, "layers: %s: %s\n", plist, !copied ? "can't be read" : status ? "launchctl refused it" : "loaded");
}

void layers_load_services(void)
{
	mkdir(LAYERS, 0755);
	mkdir(LAYERS "/services", 0755);
	read_notes("service", load, NULL);
}
