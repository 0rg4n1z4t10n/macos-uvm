/*
 * macOS as the guest keeps the names and the contents of files on a virtio-fs without ever asking whether they still hold.
 * Its own agent can make it forget both (the operation "refresh" of docs/spec/agent-protocol.md), so the host's file events
 * go there. Changes that the guest made itself come from this process and are left out.
 */
#include <errno.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <CoreFoundation/CoreFoundation.h>
#include <CoreServices/CoreServices.h>
#include <dlfcn.h>
#endif
#include <xhyve/fuse_server.h>
#include <xhyve/share_watch.h>

#define AGENT_PORT 7070
#define FRAME_REQUEST 1
#define FRAME_RESPONSE 10
#define FRAME_HEADER 5
/* More changes than this at once, and the guest forgets everything. */
#define MOST_PATHS 20000
/* The agent takes requests of up to 4 MB. */
#define ROOM (1 << 20)
#define ANSWER_WAIT 20
#define TRIES 5
#define TRY_AGAIN 200000
#define SETTLE_MOST 10

const char *uvm_vsock_dir(uint32_t *cid);

struct paths {
	char **list;
	size_t count, room;
	bool all;
};

struct share_watch {
	struct fuse_server *fs;
	char path[MAXPATHLEN];
	uint64_t top_inode;
	pthread_mutex_t mtx;
	pthread_cond_t work, idle;
	bool begun;
	uint64_t started, done;		/* batches passed on */
	void (*flush)(struct share_watch *);
#ifdef __APPLE__
	FSEventStreamRef stream;
	__typeof__(FSEventStreamFlushSync) *flush_sync;
#endif
	struct paths changed;
	char *text;
	size_t len, in_text;
	bool in_contents;
	bool useless;		/* the agent doesn't know how */
};

static void
paths_clear(struct paths *p)
{
	for (size_t i = 0; i < p->count; i++)
		free(p->list[i]);
	free(p->list);
	memset(p, 0, sizeof(*p));
}

void
share_watch_changed(struct share_watch *w, const char *path)
{
	struct paths *p = &w->changed;
	char *copy = NULL;

	pthread_mutex_lock(&w->mtx);
	if (path != NULL && !p->all && p->count < MOST_PATHS && (copy = strdup(path)) != NULL) {
		if (p->count == p->room) {
			size_t room = p->room == 0 ? 64 : p->room * 2;
			char **list = realloc(p->list, room * sizeof(*list));

			if (list == NULL) {
				free(copy);
				copy = NULL;
			} else {
				p->list = list;
				p->room = room;
			}
		}
		/* An editor's save is a handful of events for the same name. */
		if (copy != NULL && p->count > 0 && strcmp(p->list[p->count - 1], copy) == 0)
			free(copy);
		else if (copy != NULL)
			p->list[p->count++] = copy;
	}
	if (copy == NULL) {
		paths_clear(p);
		p->all = true;
	}
	pthread_cond_signal(&w->work);
	pthread_mutex_unlock(&w->mtx);
}

/* --- to the agent --- */

static bool
read_all(int fd, void *buf, size_t n)
{
	for (uint8_t *p = buf; n > 0;) {
		ssize_t got = read(fd, p, n);

		if (got < 0 && errno == EINTR)
			continue;
		if (got <= 0)
			return (false);
		p += got;
		n -= (size_t)got;
	}
	return (true);
}

/* Returns 0 once the agent has done it, 1 if it doesn't know the operation, -1 without an answer. */
static int
ask_agent(const char *text, size_t len)
{
	struct sockaddr_un addr = { .sun_family = AF_UNIX };
	struct timeval wait = { .tv_sec = ANSWER_WAIT };
	uint32_t cid = 0;
	const char *dir = uvm_vsock_dir(&cid);
	uint8_t head[FRAME_HEADER], answer[256];
	char hello[64];
	int fd, n, result = -1, on = 1;

	if (dir == NULL || (size_t)snprintf(addr.sun_path, sizeof(addr.sun_path), "%s/connect", dir) >= sizeof(addr.sun_path))
		return (1);
	if ((fd = socket(AF_UNIX, SOCK_STREAM, 0)) < 0)
		return (-1);
#ifdef SO_NOSIGPIPE
	setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
#else
	(void)on;
#endif
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof(wait));
	n = snprintf(hello, sizeof(hello), "%08x.%08x\n", cid, AGENT_PORT);
	hello[n++] = FRAME_REQUEST;
	for (int shift = 24; shift >= 0; shift -= 8)
		hello[n++] = (char)(len >> shift);
	if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0 && send(fd, hello, (size_t)n, MSG_NOSIGNAL) == n) {
		size_t done = 0;

		while (done < len) {
			ssize_t sent = send(fd, text + done, len - done, MSG_NOSIGNAL);

			if (sent < 0 && errno == EINTR)
				continue;
			if (sent <= 0)
				break;
			done += (size_t)sent;
		}
		if (done == len && read_all(fd, head, sizeof(head))) {
			size_t size = MIN((size_t)head[3] << 8 | head[4], sizeof(answer) - 1);

			result = head[0] == FRAME_RESPONSE ? 0 : 1;
			if (result != 0 && read_all(fd, answer, size)) {
				answer[size] = '\0';
				fprintf(stderr, "virtio-fs: the guest won't see changes on the host: %s\r\n", (char *)answer);
			}
		}
	}
	close(fd);
	return (result);
}

static void
text_begin(struct share_watch *w)
{
	w->len = (size_t)snprintf(w->text, ROOM, "{\"op\":\"refresh\",\"top\":\"%llu\",\"%s\":[", (unsigned long long)w->top_inode,
				  w->in_contents ? "contents" : "names");
	w->in_text = 0;
}

static void
text_send(struct share_watch *w)
{
	int e = -1;

	if (w->in_text == 0 || w->useless)
		return;
	memcpy(w->text + w->len, "]}", 2);
	for (int i = 0; i < TRIES && (e = ask_agent(w->text, w->len + 2)) < 0; i++)
		usleep(TRY_AGAIN);
	w->useless = e > 0;
	text_begin(w);
}

static void
add_path(void *arg, const char *path)
{
	struct paths *p = arg;

	if (p->count == p->room) {
		size_t room = p->room == 0 ? 64 : p->room * 2;
		char **list = realloc(p->list, room * sizeof(*list));

		if (list == NULL)
			return;
		p->list = list;
		p->room = room;
	}
	if ((p->list[p->count] = strdup(path)) != NULL)
		p->count++;
}

static void
text_add(struct share_watch *w, const char *path)
{
	/* Each byte may take six, and the end needs its two. */
	if (w->len + strlen(path) * 6 + 5 > ROOM)
		text_send(w);
	if (w->in_text++ > 0)
		w->text[w->len++] = ',';
	w->text[w->len++] = '"';
	for (const char *c = path; *c != '\0'; c++) {
		if (*c == '"' || *c == '\\')
			w->text[w->len++] = '\\';
		if ((unsigned char)*c < ' ')
			w->len += (size_t)snprintf(w->text + w->len, 7, "\\u%04x", *c);
		else
			w->text[w->len++] = *c;
	}
	w->text[w->len++] = '"';
}

static int
by_name(const void *a, const void *b)
{
	return (strcmp(*(char *const *)a, *(char *const *)b));
}

/* Making a file and writing to it are several events. */
static void
only_once(struct paths *p)
{
	size_t n = 0;

	if (p->count == 0)
		return;
	qsort(p->list, p->count, sizeof(*p->list), by_name);
	for (size_t i = 1; i < p->count; i++)
		if (strcmp(p->list[i], p->list[n]) == 0)
			free(p->list[i]);
		else
			p->list[++n] = p->list[i];
	p->count = n + 1;
}

static double
seconds(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return ((double)t.tv_sec + (double)t.tv_nsec / 1e9);
}

static void *
teller(void *arg)
{
	struct share_watch *w = arg;
	const char *trace = getenv("UVM_VMM_FS_TRACE");
	bool left = false;

#ifdef __APPLE__
	pthread_setname_np("folder changes");
#endif
	for (;;) {
		struct paths changed, batch = { 0 }, open = { 0 };

		pthread_mutex_lock(&w->mtx);
		w->done = w->started;
		pthread_cond_broadcast(&w->idle);
		while (w->changed.count == 0 && !w->changed.all) {
			struct timespec until;

			if (!left) {
				pthread_cond_wait(&w->work, &w->mtx);
				continue;
			}
			clock_gettime(CLOCK_REALTIME, &until);
			until.tv_sec++;
			if (pthread_cond_timedwait(&w->work, &w->mtx, &until) == ETIMEDOUT)
				left = fuse_server_let_go(w->fs);
		}
		w->started++;
		changed = w->changed;
		memset(&w->changed, 0, sizeof(w->changed));
		pthread_mutex_unlock(&w->mtx);

		if (changed.all)
			fuse_server_known(w->fs, add_path, &batch);
		only_once(&changed);
		for (size_t i = 0; i < changed.count; i++)
			fuse_server_alike(w->fs, changed.list[i], add_path, &batch);
		only_once(&batch);
		size_t names = 0;
		double began = seconds();
		w->in_contents = false;
		text_begin(w);
		for (size_t i = 0; i < batch.count; i++)
			switch (fuse_server_stale(w->fs, batch.list[i])) {
			case FUSE_STALE_NAME:
				text_add(w, batch.list[i]);
				names++;
				break;
			case FUSE_STALE_CONTENTS:
				add_path(&open, batch.list[i]);
				break;
			case FUSE_STALE_NOTHING:
				break;
			}
		text_send(w);
		w->in_contents = true;
		text_begin(w);
		for (size_t i = 0; i < open.count; i++)
			text_add(w, open.list[i]);
		text_send(w);
		if (trace != NULL && *trace != '\0' && *trace != '0')
			fprintf(stderr, "uvm-vmm: fs changes: %zu paths, %zu names and %zu contents passed on in %.1f ms\r\n", changed.count, names,
				open.count, (seconds() - began) * 1000);
		paths_clear(&changed);
		paths_clear(&batch);
		paths_clear(&open);
		left = true;
	}
	return (NULL);
}

/* --- the host's file events --- */

#ifdef __APPLE__

static void
events(ConstFSEventStreamRef stream, void *arg, size_t n, void *paths, const FSEventStreamEventFlags flags[],
	const FSEventStreamEventId ids[])
{
	struct share_watch *w = arg;
	size_t top = strcmp(w->path, "/") == 0 ? 0 : strlen(w->path);

	(void)stream;
	(void)ids;
	for (size_t i = 0; i < n; i++) {
		const char *path = ((char **)paths)[i];

		if (flags[i] & (kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged))
			share_watch_changed(w, NULL);
		else if (strncmp(path, w->path, top) == 0 && path[top] == '/' && path[top + 1] != '\0')
			share_watch_changed(w, path + top + 1);
	}
}

static void
flush_events(struct share_watch *w)
{
	w->flush_sync(w->stream);
}

#ifdef UVM_KEPT
/* The process outlives the guest, so its streams have to end with it. */
static FSEventStreamRef streams[64];
static size_t stream_count;
static void *streams_from;
static pthread_mutex_t streams_lock = PTHREAD_MUTEX_INITIALIZER;

static void
stop_streams(void)
{
	static const char *const steps[] = { "FSEventStreamStop", "FSEventStreamInvalidate", "FSEventStreamRelease" };

	for (size_t i = 0; i < sizeof(steps) / sizeof(*steps); i++) {
		void (*step)(FSEventStreamRef) = (void (*)(FSEventStreamRef))dlsym(streams_from, steps[i]);

		for (size_t n = 0; step != NULL && n < stream_count; n++)
			step(streams[n]);
	}
}
#endif

/* CoreServices only comes into the process here, because loading it would slow down every start. */
static bool
listen_for_events(struct share_watch *w)
{
	const char *from = "/System/Library/Frameworks/CoreServices.framework/CoreServices";
	void *lib = dlopen(from, RTLD_LAZY | RTLD_LOCAL);
	__typeof__(FSEventStreamCreate) *create = lib ? (__typeof__(create))dlsym(lib, "FSEventStreamCreate") : NULL;
	__typeof__(FSEventStreamSetDispatchQueue) *set_queue = lib ? (__typeof__(set_queue))dlsym(lib, "FSEventStreamSetDispatchQueue") : NULL;
	__typeof__(FSEventStreamStart) *start = lib ? (__typeof__(start))dlsym(lib, "FSEventStreamStart") : NULL;
	FSEventStreamContext context = { .info = w };
	CFStringRef path;
	CFArrayRef paths;
	FSEventStreamRef stream;

	w->flush_sync = lib ? (__typeof__(w->flush_sync))dlsym(lib, "FSEventStreamFlushSync") : NULL;
	if (create == NULL || set_queue == NULL || start == NULL || w->flush_sync == NULL)
		return (false);
	path = CFStringCreateWithFileSystemRepresentation(NULL, w->path);
	paths = CFArrayCreate(NULL, (const void **)&path, 1, &kCFTypeArrayCallBacks);
	stream = create(NULL, events, &context, paths, kFSEventStreamEventIdSinceNow, 0.01,
		kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf |
		kFSEventStreamCreateFlagWatchRoot);
	CFRelease(paths);
	CFRelease(path);
	if (stream == NULL)
		return (false);
	set_queue(stream, dispatch_queue_create("uvm.folder", DISPATCH_QUEUE_SERIAL));
	w->stream = stream;
#ifdef UVM_KEPT
	pthread_mutex_lock(&streams_lock);
	if (stream_count == sizeof(streams) / sizeof(*streams))
		abort();
	if (stream_count == 0)
		atexit(stop_streams);
	streams_from = lib;
	streams[stream_count++] = stream;
	pthread_mutex_unlock(&streams_lock);
#endif
	w->flush = flush_events;
	return (start(stream));
}

#else

/* Linux on the host is for tests, which call share_watch_changed(). */
static bool
listen_for_events(struct share_watch *w)
{
	(void)w;
	return (true);
}

#endif

struct share_watch *
share_watch_new(const char *path)
{
	struct share_watch *w = calloc(1, sizeof(*w));

	if (w == NULL || (w->text = malloc(ROOM)) == NULL || realpath(path, w->path) == NULL) {
		if (w != NULL)
			free(w->text);
		free(w);
		return (NULL);
	}
	pthread_mutex_init(&w->mtx, NULL);
	pthread_cond_init(&w->work, NULL);
	pthread_cond_init(&w->idle, NULL);
	return (w);
}

void
share_watch_serves(struct share_watch *w, struct fuse_server *fs)
{
	w->fs = fs;
}

void
share_watch_settle(void *arg)
{
	struct share_watch *w = arg;
	void (*flush)(struct share_watch *);
	struct timespec until;
	uint64_t upto;

	pthread_mutex_lock(&w->mtx);
	flush = w->begun ? w->flush : NULL;
	pthread_mutex_unlock(&w->mtx);
	if (flush != NULL)
		flush(w);
	clock_gettime(CLOCK_REALTIME, &until);
	until.tv_sec += SETTLE_MOST;
	pthread_mutex_lock(&w->mtx);
	upto = w->started + (w->changed.count > 0 || w->changed.all);
	while (w->begun && w->done < upto &&
	    pthread_cond_timedwait(&w->idle, &w->mtx, &until) == 0)
		;
	pthread_mutex_unlock(&w->mtx);
}

void
share_watch_begin(void *arg, uint64_t top_inode)
{
	struct share_watch *w = arg;
	pthread_t thread;

	/* The guest introduces itself with each mount. */
	pthread_mutex_lock(&w->mtx);
	w->top_inode = top_inode;
	if (!w->begun) {
		w->begun = true;
		if (pthread_create(&thread, NULL, teller, w) != 0 || !listen_for_events(w))
			fprintf(stderr, "virtio-fs: cannot watch %s: the guest won't see all changes on the host\r\n", w->path);
	}
	pthread_mutex_unlock(&w->mtx);
}
