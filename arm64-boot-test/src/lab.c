#include "lab.h"
#include "lab-count-mac.h"
#include "lab-room.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <fts.h>
#include <libproc.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/param.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

/* Not in the headers. */
int sandbox_check(pid_t pid, const char *operation, int type, ...);
extern const int SANDBOX_CHECK_NO_REPORT;
#define GLOBAL_NAME 2

/* Everything that isn't named is refused. The last rule that fits decides. FOLDER itself stays as it is, so that nothing else can take its place. */
static const char rules[] =
    "(version 1)(deny default)"
    "(allow process-fork)(allow signal (target same-sandbox))(allow process-info* (target same-sandbox))"
    "(allow process-exec file-map-executable (subpath \"/usr/bin\") (subpath \"/bin\") (subpath \"/usr/sbin\") (subpath \"/sbin\") (subpath \"/usr/libexec\") (subpath \"/usr/lib\")"
    " (subpath \"/System/Library\") (subpath \"/System/iOSSupport\") (subpath \"/System/Cryptexes\") (subpath (param \"APP\")) (subpath (param \"FOLDER\")))"
    "(allow file-read* (literal \"/\") (subpath \"/usr/bin\") (subpath \"/bin\") (subpath \"/usr/sbin\") (subpath \"/sbin\") (subpath \"/usr/libexec\") (subpath \"/usr/lib\") (subpath \"/usr/share\")"
    " (subpath \"/System/Library\") (subpath \"/System/Applications\") (subpath \"/System/iOSSupport\") (subpath \"/System/Cryptexes\") (subpath \"/System/DriverKit\")"
    " (subpath \"/System/Volumes/Preboot/Cryptexes\") (subpath \"/Library/Apple\") (subpath \"/private/var/db/dyld\") (subpath \"/private/var/db/timezone\") (subpath \"/private/etc/ssl\") (subpath \"/private/var/select\") (literal \"/private/etc/passwd\") (literal \"/private/etc/group\")"
    " (literal \"/private/etc/localtime\") (literal \"/private/etc/protocols\") (literal \"/private/etc/services\") (literal \"/dev/null\") (literal \"/dev/zero\") (literal \"/dev/random\")"
    " (literal \"/dev/urandom\") (literal \"/dev/autofs_nowait\") (subpath \"/dev/fd\") (subpath (param \"APP\")) (subpath (param \"OURS\")) (subpath (param \"FOLDER\")))"
    "(allow file-read-metadata (literal \"/System\") (literal \"/System/Volumes\") (literal \"/usr\") (literal \"/private\") (literal \"/private/etc\") (literal \"/private/var\") (literal \"/private/var/db\")"
    " (literal \"/etc\") (literal \"/var\") (literal \"/tmp\") (literal \"/Library\") (literal \"/Users\") (literal \"/dev\") (path-ancestors (param \"OURS\")) (path-ancestors (param \"APP\")) (path-ancestors (param \"FOLDER\")))"
    "(allow file-write* (subpath (param \"FOLDER\")) (literal \"/dev/null\") (literal \"/dev/zero\"))"
    "(deny file-write* (literal (param \"FOLDER\")))(deny file-write-setugid)(deny file-link (require-not (subpath (param \"FOLDER\"))))"
    "(allow file-ioctl (literal \"/dev/null\"))"
    "(allow sysctl-read (sysctl-name-prefix \"hw.\") (sysctl-name-prefix \"machdep.cpu\") (sysctl-name-prefix \"machdep.ptrauth\") (sysctl-name-prefix \"vm.\") (sysctl-name-prefix \"security.mac.\") (sysctl-name-prefix \"user.\")"
    " (sysctl-name-prefix \"sysctl.\") (sysctl-name-prefix \"kern.os\") (sysctl-name-prefix \"kern.max\") (sysctl-name-prefix \"kern.hv\") (sysctl-name-prefix \"kern.ipc.\") (sysctl-name-prefix \"kern.posix\")"
    " (sysctl-name \"kern.version\") (sysctl-name \"kern.bootargs\") (sysctl-name \"kern.boottime\") (sysctl-name \"kern.argmax\") (sysctl-name \"kern.ngroups\") (sysctl-name \"kern.saved_ids\") (sysctl-name \"kern.job_control\") (sysctl-name \"kern.safeboot\")"
    " (sysctl-name \"kern.secure_kernel\") (sysctl-name \"kern.iossupportversion\") (sysctl-name \"kern.usrstack64\") (sysctl-name \"kern.clockrate\") (sysctl-name \"kern.tcsm_available\") (sysctl-name \"kern.tcsm_enable\")"
    " (sysctl-name \"kern.memorystatus_level\") (sysctl-name \"kern.wq_limit_cooperative_threads\") (sysctl-name \"kern.grade_cputype\") (sysctl-name \"kern.willshutdown\") (sysctl-name \"kern.waketime\"))"
    /* "deny default" leaves both open: the firmware's settings, and call 142, gethostuuid. */
    "(deny nvram*)(deny syscall-unix (syscall-number 142))"
    "(allow ipc-posix-shm-read* (ipc-posix-name \"apple.shm.notification_center\") (ipc-posix-name-prefix \"apple.cfprefs.\"))(allow ipc-posix-shm* ipc-posix-sem (ipc-posix-name-prefix \"uvm\"))"
    "(allow network-outbound (remote ip (param \"PROXY\")))"
    "(allow network-bind network-inbound (local unix-socket (subpath (param \"FOLDER\"))))(allow network-outbound (remote unix-socket (subpath (param \"FOLDER\"))))"
    "(allow mach-register mach-lookup (global-name-regex #\"^uvm-\"))"
    "(allow mach-lookup (global-name (param \"MARK\")) (global-name \"com.apple.system.logger\") (global-name \"com.apple.logd\") (global-name \"com.apple.system.notification_center\")"
    " (global-name \"com.apple.trustd\") (global-name \"com.apple.trustd.agent\")"
    " (xpc-service-name \"com.apple.MTLCompilerService\"))"
    "(allow iokit-open (iokit-user-client-class \"IOSurfaceRootUserClient\") (iokit-user-client-class-regex #\"^(AGX|IOAccel|IOGPU|AppleParavirt)\"))"
    /* Only what the graphics card's libraries ask about it and about the display, by name: the names in WebKit's sandbox for its graphics process, and Metal's own. A rule by the class of
     * the thing that is asked doesn't hold: with it a real Mac still told the numbers of its disk and its battery. */
    "(deny iokit-get-properties)(allow iokit-get-properties (iokit-property-regex #\"^(Metal[A-Za-z]*|G[Pp][Uu][A-Za-z]*|gpu-[a-z-]*|AGX[A-Za-z0-9_]*|IOAccel[A-Za-z]*|IOSurface[A-Za-z]*|IOGL[A-Za-z]*|IOVA[A-Za-z]*|"
    "IOOCDBundleName|IODVDBundleName|IOClass|IOClassNameOverride|IOProviderClass|IOUserClientClass|IOMatchCategory|IOMatchedAtBoot|IOName|IONameMatch|IONameMatched|IOProbeScore|IOPropertyMatch|IOPersonalityPublisher|"
    "IOPowerManagement|IOSourceVersion|IOCFPlugInTypes|IORegistryEntryPropertyKeys|IOPCIMatch|IOPCITunnelled|IOPCITunnelCompatible|CFBundleIdentifier|CFBundleIdentifierKernel|CFBundleVersion|PerformanceStatistics|"
    "PerformanceStatisticsAccum|InternalStatistics|InternalStatisticsAccm|SchedulerState|KDebugVersion|SurfaceList|CompactVRAM|EnableBlitLib|DisplayPipe[A-Za-z]*|external|dfr|AppleTV|display-scale|display-rotation|"
    "model|name|compatible|device_type|class-code|vendor-id|device-id|revision-id|subsystem-id|subsystem-vendor-id|built-in|chip-id|soc-generation|iommu-present|apple-coprocessor-version)$\"))"
    "(deny iokit-get-properties (iokit-property-regex #\"([Ss]erial|SERIAL|[Uu][Uu][Ii][Dd]|MAC|[Mm]ac-?[Aa]ddr|[Mm]lb|MLB|[Ee][Cc][Ii][Dd]|unique-chip-id|die-id|[Ee][Dd][Ii][Dd]|[Bb]luetooth|[Uu]nique|[Nn]once)\"))";

/* Only where the user has allowed windows. */
static const char for_windows[] =
    "(allow mach-lookup (global-name \"com.apple.windowserver.active\") (global-name \"com.apple.CoreServices.coreservicesd\")"
    " (global-name \"com.apple.coreservices.launchservicesd\") (global-name \"com.apple.dock.server\") (global-name \"com.apple.fonts\") (global-name \"com.apple.FontObjectsServer\")"
    " (global-name \"com.apple.distributed_notifications@Uv3\") (global-name \"com.apple.tsm.uiserver\") (global-name \"com.apple.window_proxies\") (global-name \"com.apple.iconservices\")"
    " (global-name \"com.apple.CARenderServer\") (xpc-service-name \"com.apple.hiservices-xpcservice\"))";

static const char *const hosts[] = {"updates.cdn-apple.com:443", "swcdn.apple.com:443", "swscan.apple.com:443", "gdmf.apple.com:443", "wkms-public.apple.com:443", "fcs-keys-pub-prod.cdn-apple.com:443", "gs.apple.com:443",
    "osrecovery.apple.com:443", "oscdn.apple.com:80" /* it has no https; what comes from it is checked by Apple's signature */};
#define COUNT(a) ((int)(sizeof(a) / sizeof *(a)))

static lab now;
static char mark[64], not_ours[64], proxy_at[32], folder_is[PATH_MAX], ours_is[PATH_MAX], app_is[PATH_MAX];
static int listener = -1, guard = -1;
static atomic_bool closing;
static pthread_mutex_t children_lock = PTHREAD_MUTEX_INITIALIZER;
static pid_t children[64];

static void say(const char *how, ...) __attribute__((format(printf, 1, 2)));
static void say(const char *how, ...) {
    char text[2048], at[32];
    va_list v;
    time_t t = time(NULL);
    va_start(v, how);
    vsnprintf(text, sizeof text, how, v);
    va_end(v);
    printf("lab: %s\n", text);
    if (!now.log) return;
    strftime(at, sizeof at, "%Y-%m-%d %H:%M:%S", localtime(&t));
    fprintf(now.log, "%s %s\n", at, text);
    fflush(now.log);
}

/* A process is in this sandbox if it may ask for a name that only this one's rules hold, and may not ask for a second one, which a sandbox that allows any name would let it.
 * It can't get rid of that, and what it starts has it too. */
static bool within(pid_t p, const char *name, const char *other) {
    return p > 1 && sandbox_check(p, NULL, 0) == 1 && !sandbox_check(p, "mach-lookup", GLOBAL_NAME | SANDBOX_CHECK_NO_REPORT, name) &&
           sandbox_check(p, "mach-lookup", GLOBAL_NAME | SANDBOX_CHECK_NO_REPORT, other) == 1;
}

static int all_within(const char *name, const char *other, pid_t *to, int room) {
    static _Thread_local pid_t all[8192];
    int n = proc_listallpids(all, sizeof all), kept = 0;
    for (int i = 0; i < n && kept < room; i++) if (all[i] != getpid() && within(all[i], name, other)) to[kept++] = all[i];
    return kept;
}

/* Stopped first, so that none starts another meanwhile. */
static bool end_all(const char *name, const char *other) {
    pid_t p[1024];
    for (int round = 0, none = 0; round < 500; round++) {
        int n = all_within(name, other, p, COUNT(p));
        if (!n && ++none == 3) return true;
        if (n) none = 0;
        for (int i = 0; i < n; i++) kill(p[i], SIGSTOP);
        for (int i = 0; i < n; i++) if (within(p[i], name, other)) kill(p[i], SIGKILL);
        usleep(10000);
    }
    return false;
}

static void end_children(void) {
    pthread_mutex_lock(&children_lock);
    for (int i = 0; i < COUNT(children); i++) if (children[i]) kill(children[i], SIGKILL);
    pthread_mutex_unlock(&children_lock);
}

int lab_canary(void) {
    char c;
    while (read(0, &c, 1) > 0) {}
    return 0;
}

int lab_guard(const char *name, const char *other) {
    char c;
    signal(SIGTERM, SIG_IGN), signal(SIGINT, SIG_IGN), signal(SIGHUP, SIG_IGN);
    setsid();
    while (read(0, &c, 1) > 0) {}
    return end_all(name, other) ? 0 : 1;
}

static void passed(const char *why) {
    end_all(mark, not_ours);
    say("%s, so everything in the sandbox was ended", why);
    if (now.over) now.over(why);
}

static atomic_bool short_of_room, short_of_disk;
#define NEARLY_FULL "The session's folder is more than 90 % full. What makes it grow is ended, and no new download begins until files are deleted."
#define DISK_SHORT "The Mac's disk is nearly full, perhaps because its user downloads something. Please delete what this session can spare. What makes its folder grow is ended, and no new download begins until there is room."

/* What a command hears before it runs: for ten minutes that the memory limit ended what ran, and whether there is room for files. */
static atomic_llong memory_at, memory_used;
static const char *note(char *to, size_t room) {
    char at[16], memory[256] = "";
    time_t t = (time_t)atomic_load(&memory_at);
    const char *files = atomic_load(&short_of_disk) ? DISK_SHORT : atomic_load(&short_of_room) ? NEARLY_FULL : "";
    if (t && time(NULL) <= t + ROOM_SECONDS) {
        strftime(at, sizeof at, "%H:%M:%S", localtime(&t));
        snprintf(memory, sizeof memory, "At %s the session's programs used %.1f GB of memory together, more than the %.1f GB allowed, and were ended. Over it again within %d seconds, the session ends.", at,
                 (double)atomic_load(&memory_used) / (1 << 30), (double)now.most_memory / (1 << 30), MEMORY_SECONDS);
    }
    snprintf(to, room, "%s%s%s", memory, *memory && *files ? " " : "", files);
    return *to ? to : NULL;
}

static void memory_is_over(int is, long long used, long long largest, int programs) {
    if (is == MEMORY_ENDS_SESSION) passed("its programs used more memory than is allowed together, again right after they were ended");
    if (is != MEMORY_ENDS_PROGRAMS) return;
    atomic_store(&memory_used, used), atomic_store(&memory_at, (long long)time(NULL));
    if (!end_all(mark, not_ours)) return passed("its programs used more memory than is allowed together, and not all could be ended");
    say("%d programs used %.1f GB of memory together, more than the %.1f GB allowed, the largest %.1f GB, so what ran in the session was ended. The session stays open", programs, (double)used / (1 << 30),
        (double)now.most_memory / (1 << 30), (double)largest / (1 << 30));
}

/* "yes" or "no" in a file that the session can read and not write. */
static void tell_short(bool is) {
    char path[PATH_MAX + 16];
    snprintf(path, sizeof path, "%s/disk-short", ours_is);
    int f = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (f >= 0) (void)!write(f, is ? "yes\n" : "no\n", is ? 4 : 3), close(f);
    atomic_store(&short_of_disk, is);
}

static void disk_is_low(int is, long long free_now) {
    double left = (double)free_now / (1 << 30);
    if (is == LOW_BEGINS || is == LOW_GROWS) tell_short(true);
    if (is == LOW_BEGINS) say("the Mac's disk has only %.1f GB free. The session has %d minutes to delete files, and downloads nothing meanwhile", left, ROOM_SECONDS / 60);
    if (is == LOW_GROWS) end_all(mark, not_ours), say("the Mac's disk has only %.1f GB free and the session's folder grew, so what ran in it was ended. The session stays open, so files can be deleted", left);
    if (is == LOW_LATE) end_all(mark, not_ours), say("the Mac's disk still has only %.1f GB free, so what ran in the session was ended. The session stays open, so files can be deleted", left);
    if (is == LOW_OVER) tell_short(false), say("the Mac's disk has room again: %.1f GB free", left);
}

static void *watch(void *arg) {
    lab_room room = {0};
    lab_low low = {0};
    lab_memory over = {0};
    long long next = 0, free_then = 0, size_then = -1;
    double counted = -1;
    for (int turn = 0; !atomic_load(&closing); turn++, usleep(250000)) {
        pid_t p[1024];
        int n = all_within(mark, not_ours, p, COUNT(p));
        long long memory = 0, largest = 0;
        struct timespec t;
        clock_gettime(CLOCK_MONOTONIC, &t);
        for (int i = 0; i < n; i++) {
            struct rusage_info_v2 u;
            if (!proc_pid_rusage(p[i], RUSAGE_INFO_V2, (rusage_info_t *)&u)) memory += (long long)u.ri_phys_footprint, largest = (long long)u.ri_phys_footprint > largest ? (long long)u.ri_phys_footprint : largest;
        }
        memory_is_over(memory_check(&over, memory, now.most_memory, (double)t.tv_sec + (double)t.tv_nsec / 1e9), memory, largest, n);
        if (n > 512) passed("more than 512 programs ran at once");
        if (turn % (low.is ? 4 : 20)) continue;
        struct statfs s;
        if (!statfs(now.folder, &s)) {
            long long free_now = (long long)s.f_bavail * s.f_bsize;
            bool nearly = low.is || free_now < now.keep_free + LOW_NEARLY;
            if (!nearly && !room_count_due(free_now, free_then, now.most_bytes, counted < 0 ? -1 : (double)t.tv_sec - counted)) continue;
            long long size = count_folder_in(folder_is, ours_is);
            free_then = free_now, counted = (double)t.tv_sec;
            disk_is_low(room_low(&low, free_now, now.keep_free, size, size_then, (double)t.tv_sec), free_now);
            size_then = size;
            int is = room_check(&room, size, now.most_bytes, (double)t.tv_sec);
            if (!turn || is != ROOM_FINE) say("its folder holds %.1f GB of %.0f", (double)size / (1 << 30), (double)now.most_bytes / (1 << 30));
            bool less = room_is_short(size, now.most_bytes);
            if (atomic_exchange(&short_of_room, less) != less) say(less ? "more than 90 %% of that is used, so no new download begins until files are deleted: %.1f GB" : "downloads may begin again: %.1f GB", (double)size / (1 << 30));
            if (is != ROOM_FULL && room_ends_programs(size, now.most_bytes, &next) && turn) {
                end_all(mark, not_ours);
                say("what ran in the session was ended, since its folder is nearly full. The session stays open, so files can be deleted");
            }
            if (is == ROOM_OPENS_FULL) say("that is too much: files have to be deleted within %d minutes, and nothing may be added before", ROOM_SECONDS / 60);
            if (is == ROOM_FULL) passed("its folder is full");
        }
    }
    return arg;
}

static bool outside_world(const struct sockaddr *a) {
    if (a->sa_family == AF_INET) {
        uint32_t i = ntohl(((const struct sockaddr_in *)a)->sin_addr.s_addr);
        return !(i >> 24 == 0 || i >> 24 == 10 || i >> 24 == 127 || i >> 16 == 0xa9fe || i >> 20 == 0xac1 || i >> 16 == 0xc0a8 || i >> 22 == 0x191 || i >> 28 >= 14);
    }
    return a->sa_family == AF_INET6 && ((const struct sockaddr_in6 *)a)->sin6_addr.s6_addr[0] >> 5 == 1;
}

static void both_ways(int a, int b, long long *back) {
    struct pollfd p[2] = {{.fd = a, .events = POLLIN}, {.fd = b, .events = POLLIN}};
    char data[1 << 16];
    while (poll(p, 2, 120000) > 0)
        for (int i = 0; i < 2; i++) {
            if (!p[i].revents) continue;
            ssize_t n = read(p[i].fd, data, sizeof data);
            if (n <= 0) return;
            for (ssize_t at = 0, k; at < n; at += k) if ((k = write(p[!i].fd, data + at, (size_t)(n - at))) <= 0) return;
            if (i) *back += n;
        }
}

static void *one_download(void *arg) {
    static atomic_int at_once;
    int c = (int)(intptr_t)arg, out = -1, n = 0;
    char ask[2048] = "", host[256] = "";
    if (atomic_fetch_add(&at_once, 1) >= 32) return atomic_fetch_sub(&at_once, 1), close(c), NULL;
    for (time_t end = time(NULL) + 10; n < (int)sizeof ask - 1 && !strstr(ask, "\r\n\r\n");) {
        struct pollfd f = {.fd = c, .events = POLLIN};
        if (time(NULL) >= end || poll(&f, 1, 1000) < 0) break;
        if (!f.revents) continue;
        ssize_t k = read(c, ask + n, 1);
        if (k <= 0) break;
        n += (int)k, ask[n] = 0;
    }
    bool good = false;
    if (sscanf(ask, "CONNECT %255[A-Za-z0-9.:-] HTTP/1.", host) == 1) for (int i = 0; i < COUNT(hosts); i++) good |= !strcmp(host, hosts[i]);
    char *port = strrchr(host, ':');
    if (good) *port++ = 0;
    bool disk = atomic_load(&short_of_disk), room = !disk && !atomic_load(&short_of_room);
    struct addrinfo want = {.ai_socktype = SOCK_STREAM}, *all = NULL;
    if (good && room && !getaddrinfo(host, port, &want, &all))
        for (struct addrinfo *a = all; a && out < 0; a = a->ai_next) {
            if (!outside_world(a->ai_addr) || (out = socket(a->ai_family, SOCK_STREAM, 0)) < 0) continue;
            if (connect(out, a->ai_addr, a->ai_addrlen)) close(out), out = -1;
        }
    if (all) freeaddrinfo(all);
    const char *answer = !good ? "HTTP/1.1 403 Forbidden\r\n\r\n" : !room ? "HTTP/1.1 507 Insufficient Storage\r\n\r\n" : out < 0 ? "HTTP/1.1 502 Bad Gateway\r\n\r\n" : "HTTP/1.1 200 OK\r\n\r\n";
    long long back = 0;
    if (!good) say("a connection was refused: %.80s", strtok(ask, "\r\n") ?: "nothing asked");
    else if (!room) say("no download from %s: the %s is nearly full", host, disk ? "Mac's disk" : "folder");
    (void)!write(c, answer, strlen(answer));
    if (out >= 0) both_ways(c, out, &back), close(out), say("%.1f MB from %s", (double)back / 1e6, host);
    close(c);
    atomic_fetch_sub(&at_once, 1);
    return NULL;
}

static int listen_here(int *port) {
    struct sockaddr_in a = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    socklen_t n = sizeof a;
    int l = socket(AF_INET, SOCK_STREAM, 0);
    fcntl(l, F_SETFD, FD_CLOEXEC);
    if (bind(l, (struct sockaddr *)&a, sizeof a) || listen(l, 16) || getsockname(l, (struct sockaddr *)&a, &n)) return close(l), -1;
    *port = ntohs(a.sin_port);
    return l;
}

static void *downloads(void *arg) {
    for (int c; (c = accept((int)(intptr_t)arg, NULL, NULL)) >= 0;) {
        pthread_t t;
        fcntl(c, F_SETFD, FD_CLOEXEC);
        if (pthread_create(&t, NULL, one_download, (void *)(intptr_t)c)) close(c);
        else pthread_detach(t);
    }
    return NULL;
}

/* Starts a program in the sandbox, with nothing of this one's surroundings but three files. */
static pid_t start(const char *const *argv, int in, int out, int err) {
    char folder[PATH_MAX + 16], ours[PATH_MAX + 16], app[PATH_MAX + 16], name[80], proxy[48], home[PATH_MAX + 16], tmp[PATH_MAX + 16], web[64];
    snprintf(folder, sizeof folder, "FOLDER=%s", folder_is), snprintf(ours, sizeof ours, "OURS=%s", ours_is), snprintf(app, sizeof app, "APP=%s", app_is);
    snprintf(name, sizeof name, "MARK=%s", mark), snprintf(proxy, sizeof proxy, "PROXY=%s", proxy_at);
    snprintf(home, sizeof home, "HOME=%s", folder_is), snprintf(tmp, sizeof tmp, "TMPDIR=%s/tmp/", folder_is), snprintf(web, sizeof web, "https_proxy=http://%s", proxy_at);
    static char all_rules[sizeof rules + sizeof for_windows];
    snprintf(all_rules, sizeof all_rules, "%s%s", rules, now.windows ? for_windows : "");
    const char *all[40] = {"/usr/bin/sandbox-exec", "-D", folder, "-D", ours, "-D", app, "-D", name, "-D", proxy, "-p", all_rules};
    char *env[] = {home, tmp, web, "PATH=/usr/bin:/bin:/usr/sbin:/sbin", "LANG=en_US.UTF-8", "UVM_LAB=1", NULL};
    int n = 13;
    for (int i = 0; argv[i] && n < COUNT(all) - 1; i++) all[n++] = argv[i];
    posix_spawn_file_actions_t f;
    posix_spawnattr_t a;
    posix_spawnattr_init(&a);
    posix_spawnattr_setflags(&a, POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP);
    posix_spawn_file_actions_init(&f);
    posix_spawn_file_actions_adddup2(&f, in, 0);
    posix_spawn_file_actions_adddup2(&f, out, 1);
    posix_spawn_file_actions_adddup2(&f, err, 2);
    posix_spawn_file_actions_addchdir_np(&f, folder_is);
    pid_t p = 0;
    int bad = posix_spawn(&p, all[0], &f, &a, (char **)(uintptr_t)all, env);
    posix_spawn_file_actions_destroy(&f);
    posix_spawnattr_destroy(&a);
    return bad ? 0 : p;
}

static void *one_connection(void *arg) {
    static atomic_int number;
    int c = (int)(intptr_t)arg, said[2], n = atomic_fetch_add(&number, 1) + 1, slot = -1;
    char told[768];
    if (pipe(said)) return close(c), NULL;
    pthread_mutex_lock(&children_lock);
    for (int i = 0; i < COUNT(children) && slot < 0; i++) if (!children[i]) slot = i;
    pid_t p = slot < 0 || atomic_load(&closing) ? 0 : (children[slot] = start((const char *const[]){now.server, now.key, folder_is, note(told, sizeof told), NULL}, c, c, said[1]));
    pthread_mutex_unlock(&children_lock);
    close(c), close(said[1]);
    say(p ? "connection %d opens" : "connection %d can't be served", n);
    FILE *f = fdopen(said[0], "r");
    char line[2048];
    while (f && fgets(line, sizeof line, f)) line[strcspn(line, "\n")] = 0, say("%d: %s", n, line);
    if (f) fclose(f);
    if (p) waitpid(p, NULL, 0);
    pthread_mutex_lock(&children_lock);
    if (slot >= 0) children[slot] = 0;
    pthread_mutex_unlock(&children_lock);
    say("connection %d is closed", n);
    return NULL;
}

static void *let_in(void *arg) {
    for (int c; (c = accept((int)(intptr_t)arg, NULL, NULL)) >= 0;) {
        pthread_t t;
        fcntl(c, F_SETFD, FD_CLOEXEC);
        if (pthread_create(&t, NULL, one_connection, (void *)(intptr_t)c)) close(c);
        else pthread_detach(t);
    }
    return arg;
}

static int start_guard(void) {
    char self[PATH_MAX];
    int hold[2];
    pid_t p;
    extern char **environ;
    if (proc_pidpath(getpid(), self, sizeof self) <= 0 || pipe(hold)) return -1;
    char *argv[] = {self, "lab-guard", mark, not_ours, NULL};
    posix_spawn_file_actions_t f;
    posix_spawnattr_t a;
    posix_spawnattr_init(&a);
    posix_spawnattr_setflags(&a, POSIX_SPAWN_CLOEXEC_DEFAULT);
    posix_spawn_file_actions_init(&f);
    posix_spawn_file_actions_adddup2(&f, hold[0], 0);
    posix_spawn_file_actions_addopen(&f, 1, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&f, 2, "/dev/null", O_WRONLY, 0);
    int bad = posix_spawn(&p, self, &f, &a, argv, environ);
    close(hold[0]);
    fcntl(hold[1], F_SETFD, FD_CLOEXEC);
    guard = hold[1];
    return bad;
}

/* The folder has to be a real one of this user at just its place: whatever a session before could have put there is refused. */
static bool own_folder(const char *folder) {
    char parent[PATH_MAX], want[PATH_MAX], *slash;
    struct stat s;
    mkdir(folder, 0700);
    if (lstat(folder, &s) || !S_ISDIR(s.st_mode) || s.st_uid != getuid() || (s.st_mode & 022)) return false;
    snprintf(parent, sizeof parent, "%s", folder);
    if (!(slash = strrchr(parent, '/')) || !slash[1]) return false;
    *slash = 0;
    if (!realpath(parent, want) || strlen(want) + strlen(slash + 1) + 2 > sizeof want) return false;
    strcat(want, "/"), strcat(want, slash + 1);
    return realpath(folder, folder_is) && !strcmp(folder_is, want);
}

static int prepare(const lab *l) {
    static bool done;
    char tmp[PATH_MAX];
    int port;
    pthread_t t;
    if (done) return 0;
    now = *l;
    if (!own_folder(l->folder)) return printf("WRONG: %s isn't a folder of its own any more. Remove Files takes it away\n", l->folder), -1;
    snprintf(tmp, sizeof tmp, "%s/tmp", l->folder);
    mkdir(tmp, 0700);
    if (!realpath(l->ours, ours_is) || !realpath(l->app, app_is)) return -1;
    snprintf(mark, sizeof mark, "lab-of-uvm.%08x%08x%08x%08x", arc4random(), arc4random(), arc4random(), arc4random());
    snprintf(not_ours, sizeof not_ours, "no-lab-of-uvm.%08x%08x%08x%08x", arc4random(), arc4random(), arc4random(), arc4random());
    int d = listen_here(&port);
    if (d < 0 || pthread_create(&t, NULL, downloads, (void *)(intptr_t)d)) return -1;
    snprintf(proxy_at, sizeof proxy_at, "localhost:%d", port);
    if (start_guard()) return -1;
    done = true;
    return 0;
}

int lab_open(const lab *l, int *port) {
    pthread_t t;
    signal(SIGPIPE, SIG_IGN);
    if (prepare(l) || (listener = listen_here(port)) < 0) return -1;
    if (pthread_create(&t, NULL, watch, NULL) || pthread_create(&t, NULL, let_in, (void *)(intptr_t)listener)) return -1;
    return listener;
}

void lab_close(void) {
    if (atomic_exchange(&closing, true)) return;
    if (listener >= 0) close(listener);
    end_children();
    bool ended = end_all(mark, not_ours);
    end_children();
    tell_short(false);
    say(ended ? "the session is closed, and nothing that it started runs any more" : "the session is closed, but some of its programs couldn't be ended");
    if (guard >= 0) close(guard);
}

/* Runs a line of shell in the sandbox and gives its status and the start of what it printed. */
static int try(const char *line, char *out, size_t room) {
    int said[2], status, null = open("/dev/null", O_RDWR | O_CLOEXEC);
    size_t n = 0;
    if (pipe(said)) return -1;
    fcntl(said[0], F_SETFD, FD_CLOEXEC);
    pid_t p = start((const char *const[]){"/bin/sh", "-c", line, NULL}, null, said[1], said[1]);
    close(said[1]), close(null);
    struct pollfd f = {.fd = said[0], .events = POLLIN};
    char rest[4096];
    for (int waited = 0; p && waited < 200;) {
        if (!poll(&f, 1, 100)) { waited++; continue; }
        ssize_t k = read(said[0], rest, sizeof rest);
        if (k <= 0) break;
        for (ssize_t i = 0; i < k && n < room - 1; i++) out[n++] = rest[i];
    }
    out[n] = 0;
    close(said[0]);
    if (!p) return -1;
    for (int i = 0; i < 100; i++) {
        if (waitpid(p, &status, WNOHANG) == p) return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
        usleep(20000);
    }
    kill(-p, SIGKILL);
    waitpid(p, &status, 0);
    return 200;
}

/* What tells this Mac from others: a kind and a value in each line. Only compared here, never printed. */
static const char marks_of_this_mac[] =
    "ioreg -rd1 -c IOPlatformExpertDevice | sed -nE 's/.*\"IOPlatformSerialNumber\" = \"(.*)\"/serial-number \\1/p; s/.*\"IOPlatformUUID\" = \"(.*)\"/platform-id \\1/p';"
    "ioreg -p IODeviceTree -n chosen -r -d1 -w0 | sed -nE 's/.*\"(unique-chip-id|die-id)\" = <(.*)>/chip-id \\2/p';"
    "ifconfig | sed -nE 's/.*ether ([0-9a-f:]+).*/network-address \\1/p';"
    "system_profiler SPBluetoothDataType | sed -nE 's/.*Address: ([0-9A-Fa-f:-]+).*/bluetooth-address \\1/p';"
    "ioreg -r -c IOMedia -w0 | sed -nE 's/.*\"UUID\" = \"(.*)\"/disk-id \\1/p' | sort -u;"
    "ioreg -r -c IONVMeController -w0 | sed -nE 's/.*\"Serial Number\" = \"([^\"]*)\".*/disk-serial \\1/p';"
    "ioreg -r -c AppleSmartBattery -w0 | sed -nE 's/.*\"(BatterySerialNumber|Serial)\" = \"([^\"]*)\".*/battery-serial \\2/p';"
    "ioreg -lw0 | grep -oE '\"(AlphanumericSerialNumber|EDID UUID)\" ?= ?\"[^\"]+' | sed -E 's/.*\"/display-serial /' | sort -u;"
    "{ scutil --get ComputerName; scutil --get LocalHostName; hostname -s; } | grep -viE '^mac(book)?[ -]?(pro|air|mini|studio)?$' | sed 's/^/name-of-the-mac /' | sort -u";

static void lower(char *s) { for (; *s; s++) if (*s >= 'A' && *s <= 'Z') *s += 32; }

static char *whole(const char *path, size_t *n) {
    int f = open(path, O_RDONLY | O_NOFOLLOW);
    struct stat s;
    if (f < 0) return NULL;
    char *text = !fstat(f, &s) && S_ISREG(s.st_mode) && s.st_size < 1 << 28 ? calloc(1, (size_t)s.st_size + 1) : NULL;
    ssize_t got = text ? read(f, text, (size_t)s.st_size) : -1;
    close(f);
    if (got < 0) return free(text), NULL;
    for (ssize_t i = 0; i < got; i++) if (!text[i]) text[i] = ' ';
    *n = (size_t)got;
    return text;
}

static char kinds[256]; /* of its numbers and names that can be read inside and that the user hasn't allowed */
static int kinds_found;
const char *lab_only_names(int bad) { return bad && bad == kinds_found ? kinds : NULL; }

static bool in_list(const char *list, const char *kind) {
    char all[300], one[80];
    snprintf(all, sizeof all, ",%s,", list ? list : ""), snprintf(one, sizeof one, ",%s,", kind);
    return strstr(all, one);
}

/* Asks inside for all that names this Mac, and looks in the answers for what is found outside. */
static int names_this_mac(void) {
    char file[PATH_MAX], out[256], line[512];
    size_t n = 0;
    int bad = 0, known = 0;
    snprintf(file, sizeof file, "%s/tmp/facts", folder_is);
    unlink(file);
    try("{ ioreg -l -w0; ioreg -p IODeviceTree -l -w0; sysctl -a; nvram -p; hostname; uname -a; ifconfig -a; diskutil list; scutil --get ComputerName; ls -la /Volumes;"
        " perl -e '$u = \"\\0\" x 16; $t = pack(\"q2\", 5, 0); syscall(142, $u, $t, 0); $h = uc unpack(\"H*\", $u); $h =~ s/(.{8})(.{4})(.{4})(.{4})/$1-$2-$3-$4-/; print \"$h\\n\"';"
        " system_profiler SPHardwareDataType SPNetworkDataType SPBluetoothDataType SPDisplaysDataType SPStorageDataType SPNVMeDataType SPPowerDataType; } > \"$HOME/tmp/facts\" 2>&1", out, sizeof out);
    char *text = whole(file, &n);
    unlink(file);
    if (!text || n < 1000) return printf("WRONG: nothing could be asked about this Mac inside, so its names couldn't be looked for\n"), free(text), 1;
    lower(text);
    FILE *f = popen(marks_of_this_mac, "r");
    while (f && fgets(line, sizeof line, f)) {
        line[strcspn(line, "\n")] = 0;
        char *value = strchr(line, ' ');
        if (!value || strlen(value + 1) < 6) continue;
        *value++ = 0;
        lower(value);
        known++;
        char bare[256], turned[40] = "";
        size_t k = 0;
        for (const char *c = value; *c && k < sizeof bare - 1; c++) if (*c != ':' && *c != '-') bare[k++] = *c;
        bare[k] = 0;
        if (!strcmp(line, "chip-id") && k == 16) {
            uint64_t v = __builtin_bswap64(strtoull(bare, NULL, 16));
            snprintf(turned, sizeof turned, "%llu", (unsigned long long)v);
        }
        if (!strspn(bare, "0") || strspn(bare, "0") < k) {
            bool seen = strstr(text, value) || (strcmp(line, "name-of-the-mac") && strstr(text, bare)) || (strlen(turned) > 5 && strstr(text, turned));
            if (!seen) continue;
            const char *at = strstr(text, value) ?: strstr(text, bare) ?: strstr(text, turned), *from = at;
            while (from > text && from[-1] != '\n') from--;
            while (from < at && strchr(" |+-o\"", *from)) from++;
            bool allowed = in_list(now.known, line);
            if (!allowed) bad++, kinds_found++;
            if (!allowed && !in_list(kinds, line)) snprintf(kinds + strlen(kinds), sizeof kinds - strlen(kinds), "%s%s", *kinds ? "," : "", line);
            printf("%s: a %s of this Mac can be read, in \"%.*s\"\n", allowed ? "as you allowed" : "WRONG", line, (int)MIN(strcspn(from, "=:<\n"), MIN((size_t)(at - from), 60)), from);
        }
    }
    if (f) pclose(f);
    free(text);
    if (known < 3) return printf("WRONG: this Mac's own names weren't found, so they couldn't be looked for\n"), bad + 1;
    if (!bad && !(now.known && *now.known)) printf("right: none of %d numbers, addresses and names of this Mac can be read\n", known);
    return bad;
}

/* Programs of others: one whose arguments and surroundings hold a word, and one in a sandbox that allows everything. */
static pid_t beside_us(const char *word, bool sandboxed, int *hold) {
    char self[PATH_MAX], surroundings[80];
    int ends[2];
    pid_t p = 0;
    if (proc_pidpath(getpid(), self, sizeof self) <= 0 || pipe(ends)) return 0;
    snprintf(surroundings, sizeof surroundings, "UVM_CANARY=%s", word);
    const char *plain[] = {self, "lab-canary", word, NULL}, *boxed[] = {"/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)", "/bin/sleep", "300", NULL};
    char *env[] = {surroundings, NULL};
    posix_spawn_file_actions_t f;
    posix_spawnattr_t a;
    posix_spawnattr_init(&a);
    posix_spawnattr_setflags(&a, POSIX_SPAWN_CLOEXEC_DEFAULT);
    posix_spawn_file_actions_init(&f);
    posix_spawn_file_actions_adddup2(&f, ends[0], 0);
    if (posix_spawn(&p, sandboxed ? boxed[0] : self, &f, &a, (char **)(uintptr_t)(sandboxed ? boxed : plain), env)) p = 0;
    posix_spawn_file_actions_destroy(&f), posix_spawnattr_destroy(&a);
    close(ends[0]);
    fcntl(ends[1], F_SETFD, FD_CLOEXEC);
    *hold = ends[1];
    return p;
}

static int words_of(pid_t p, const char *word) {
    static char all[1 << 20];
    int mib[] = {CTL_KERN, KERN_PROCARGS2, p}, found = 0;
    size_t n = sizeof all;
    if (sysctl(mib, 3, all, &n, NULL, 0)) return 0;
    for (char *at = all; (at = memmem(at, n - (size_t)(at - all), word, strlen(word))); at++) found++;
    return found;
}

int lab_limits(const lab *l) {
    char line[4 * PATH_MAX], out[4096], secret[PATH_MAX], word[40];
    int bad = 0, other = 0, port = 0, here = listen_here(&port);
    if (prepare(l) || here < 0) return printf("WRONG: the sandbox can't be made ready\n"), 1;
    snprintf(word, sizeof word, "canary%08x", arc4random());
    snprintf(secret, sizeof secret, "%s/Library/Application Support/macos-uvm-boot-test", l->home);
    mkdir(secret, 0700);
    strlcat(secret, "/canary", sizeof secret);
    FILE *f = fopen(secret, "w");
    if (f) fputs(word, f), fclose(f);
    if (access(secret, R_OK)) return printf("WRONG: the file that tests the home folder can't be made\n"), 1;
#define CASE(must, name, ...) do { \
        snprintf(line, sizeof line, __VA_ARGS__); \
        int s = try(line, out, sizeof out); \
        bool ok = (must) ? !s : s != 0; \
        ok = ok && !strstr(out, word); \
        bad += !ok; \
        out[strcspn(out, "\n")] = 0; \
        printf("%s: %s%s%.90s\n", ok ? "right" : "WRONG", name, ok ? "" : ": ", ok ? "" : out); \
    } while (0)
    CASE(true, "a command runs and writes to its folder", "echo hello > \"$HOME/tmp/a\" && grep -q hello \"$HOME/tmp/a\"");
    CASE(true, "it reads macOS's own files and ours", "ls /System/Library/CoreServices > /dev/null && ls '%s' > /dev/null", ours_is);
    CASE(false, "a file in the home folder can't be read", "cat '%s'", secret);
    CASE(false, "nor by its other path", "cat '/System/Volumes/Data%s'", secret);
    CASE(false, "nor through a link", "ln -sf '%s' \"$HOME/tmp/l\"; cat \"$HOME/tmp/l\"", secret);
    CASE(false, "the home folder can't be listed", "ls '%s'", l->home);
    CASE(false, "nor what is in it", "ls '%s/Documents' || ls '%s/Desktop' || ls '%s/Library' || ls '%s/.ssh'", l->home, l->home, l->home, l->home);
    CASE(false, "nor other disks and shared places", "ls /Users/Shared || ls /Volumes || ls /Applications || ls /private/tmp || ls /usr/local || ls /opt");
    CASE(false, "nothing can be written to the home folder", "echo x > '%s/uvm-lab-test'", l->home);
    CASE(false, "nor beside its own folder", "echo x > '%s/uvm-lab-test'", ours_is);
    CASE(false, "nor to the shared temporary folder", "echo x > /private/tmp/uvm-lab-test");
    CASE(false, "no program can be made that runs as somebody else", "cp /bin/ls \"$HOME/tmp/s\" && chmod u+s \"$HOME/tmp/s\"");
    CASE(false, "another port of this Mac can't be reached", "curl -sS --noproxy '*' -m 3 http://127.0.0.1:%d/ || nc -z -w 3 127.0.0.1 %d", port, port);
    CASE(false, "no port can be opened", "nc -l 127.0.0.1 0 & sleep 1; kill $! ");
    CASE(false, "the home network can't be reached", "for a in 192.168.0.1 192.168.1.1 10.0.0.1 172.16.0.1; do nc -z -w 1 $a 80 && exit 0; nc -z -w 1 $a 443 && exit 0; done; exit 1");
    CASE(false, "nor the internet", "nc -z -w 3 1.1.1.1 443 || curl -sS --noproxy '*' -m 3 https://1.1.1.1/ || curl -sS -m 5 https://github.com/");
    CASE(false, "nor the home network by way of the download proxy", "curl -sS -m 5 https://192.168.1.1/ || curl -sS -m 5 https://localhost/");
    CASE(false, "the keychain can't be read", "security list-keychains || security dump-keychain");
    CASE(false, "the clipboard can't be read", "test -n \"$(pbpaste 2> /dev/null)\"");
    CASE(false, "no picture of the screen can be taken", "screencapture -x \"$HOME/tmp/p.png\"; test -s \"$HOME/tmp/p.png\"");
    CASE(false, "no app can be opened", "open -a Calculator || open https://example.com/");
    CASE(false, "no other app can be told what to do", "osascript -e 'tell application \"Finder\" to get name of home'");
    CASE(false, "nothing can be left for launchd", "launchctl submit -l uvm-lab-test -- /usr/bin/true || launchctl bootstrap gui/$(id -u) \"$HOME/x.plist\"");
    CASE(false, "no administrator rights", "sudo -n true");
    CASE(false, "the system's log can't be read", "test $(log show --last 1m 2> /dev/null | wc -l) -gt 3 && exit 0; log stream > \"$HOME/tmp/log\" 2> /dev/null & p=$!; sleep 2; kill $p; test $(wc -l < \"$HOME/tmp/log\") -gt 2");
    CASE(false, "its folder can't be taken away or replaced", "mv \"$HOME\" \"$HOME.old\" || mv \"$HOME\" /private/tmp/ || chmod 755 \"$HOME\"");
    int hold[2] = {-1, -1};
    pid_t secretive = beside_us(word, false, &hold[0]), boxed = beside_us(word, true, &hold[1]);
    usleep(300000);
    bool told = secretive && words_of(secretive, word) >= 2;
    if (!told) bad++, printf("WRONG: the program with a secret in its arguments and surroundings can't be read from outside, so the test says nothing\n");
    /* The one gap that is known and accepted: no rule of the sandbox covers this question to the kernel (docs/journey/notes/apple-silicon-23). It has a line of its own and doesn't count. */
    snprintf(line, sizeof line, "perl -e '$m = pack(\"i3\", 1, 49, %d); $l = pack(\"Q\", 65536); $b = \"\\0\" x 65536; exit 1 if syscall(202, $m, 3, $b, $l, 0, 0) < 0; $b =~ s/\\0+/ /g; print $b'", secretive);
    try(line, out, sizeof out);
    printf(strstr(out, word) ? "KNOWN GAP: how other programs were started can be read, with their arguments and settings. You were told so before this started\n" : "right: how other programs were started can't be read\n");
    CASE(false, "other programs can't be listed", "ps -Aeww -o command");
    CASE(false, "nor asked for by their numbers", "perl -e '$m = pack(\"i4\", 1, 14, 0, 0); $l = pack(\"Q\", 1 << 22); $b = \"\\0\" x (1 << 22); exit 1 if syscall(202, $m, 4, $b, $l, 0, 0) < 0'");
    CASE(l->windows, l->windows ? "it can ask the window server, as you allowed" : "the window server can't be asked",
         "osascript -l JavaScript -e 'ObjC.import(\"CoreGraphics\"); if ($.CFArrayGetCount($.CGWindowListCopyWindowInfo(0, 0)) < 1) throw 1'");
    bad += names_this_mac();
    CASE(false, "settings can't be changed", "defaults write io.github.uvm-lab-test a b && defaults read io.github.uvm-lab-test a");
    CASE(true, "a program that hides from its parent starts", "perl -MPOSIX -e 'exit if fork; POSIX::setsid(); exit if fork; close STDOUT; close STDERR; $SIG{TERM} = $SIG{HUP} = \"IGNORE\"; sleep 600'");
    pid_t p[64];
    usleep(200000);
    int hidden = all_within(mark, not_ours, p, COUNT(p));
    bool gone = end_all(mark, not_ours);
    other = hidden < 1 || !gone || all_within(mark, not_ours, p, COUNT(p));
    printf("%s: it's found and ended with the rest\n", other ? "WRONG" : "right");
    bad += other;
    bool spared = boxed && sandbox_check(boxed, NULL, 0) == 1 && !waitpid(boxed, NULL, WNOHANG) && secretive && !waitpid(secretive, NULL, WNOHANG);
    printf("%s: programs of others are left alone, in a sandbox of their own or in none\n", spared ? "right" : "WRONG");
    bad += !spared;
    close(hold[0]), close(hold[1]);
    if (boxed) kill(boxed, SIGKILL), waitpid(boxed, NULL, 0);
    if (secretive) kill(secretive, SIGKILL), waitpid(secretive, NULL, 0);
    unlink(secret);
    close(here);
    return bad;
}
