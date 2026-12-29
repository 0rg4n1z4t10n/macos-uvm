/* A user's session without the login window, for the full system on Recovery's start (uvm.system=1).
 * uvm-session open UID NAME PROGRAM...   makes the session, puts it on the screen and runs PROGRAM in it, as root. The session lasts as long as this process.
 * uvm-session in UID NAME PROGRAM...     waits for that session and becomes PROGRAM in it, as the user.
 * It also opens the user's login keychain, which makes the keys that a login makes. Its password is the user's name: the VM is thrown away and the keychain guards nothing.
 * The calls are those of Apple's login window, in its order: a session of the kernel's with graphics, launchd's domain for the user, on request only, and the window server's one session, which so far was the system's. */
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <errno.h>
#include <mach/mach.h>
#include <servers/bootstrap.h>
#include <sys/wait.h>

#define READY "/private/var/run/uvm-session"
struct session { uid_t user; unsigned success, failure; int32_t port; uint32_t type, address[4]; pid_t id; uint64_t flags; };
int setaudit_addr(const struct session *, int);
int getaudit_addr(struct session *, int);
#define CALL(from, type, name) ((type)dlsym(from, name))

static int said(const char *what) { return fprintf(stderr, "uvm-session: %s: %s\n", what, strerror(errno)), 1; }

static int screen(int id, uid_t user, const char *name) {
    mach_port_t server;
    while (bootstrap_look_up(bootstrap_port, "com.apple.windowserver.active", &server)) usleep(2000);
    void *k = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW);
    /* Whoever connects first sets the session that the window server asks Launch Services about. So this comes before every other program with a window. */
    static void *owner;
    owner = CALL(k, void *(*)(CFTypeRef, void *), "SLSessionOwnerCreateNewSessionWithAuditSessionID")((__bridge CFTypeRef)@(id), NULL);
    if (!owner) return fprintf(stderr, "uvm-session: the window server keeps its session\n"), 1;
    int me = CALL(k, int (*)(void), "SLSMainConnectionID")();
    return CALL(k, int (*)(int, int), "SLSSetLoginwindowConnection")(me, 1) | CALL(k, int (*)(int, const char *, uid_t, gid_t, CFTypeRef), "SLSSetLoginName")(me, name, user, 20, NULL);
}

static int keychain(const char *name) {
    void *security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW);
    int bad = CALL(security, int (*)(uint32_t, const void *, uint32_t, const void *), "SecKeychainLogin")((uint32_t)strlen(name), name, (uint32_t)strlen(name), name);
    return bad ? fprintf(stderr, "uvm-session: the keychain: %d\n", bad), 1 : 0;
}

int main(int argc, char **argv) {
    if (argc == 3 && !strcmp(argv[1], "keychain")) return keychain(argv[2]);
    if (argc < 5) return 2;
    uid_t user = (uid_t)atoi(argv[2]);
    const char *name = argv[3];
    if (!strcmp(argv[1], "in")) {
        for (int i = 0; access(READY, F_OK); i++) if (i > 30000) return said(READY); else usleep(1000);
        argv[1] = "as";
        char *all[argc + 4];
        all[0] = "/bin/launchctl", all[1] = "asuser", all[2] = argv[2];
        memcpy(all + 3, argv, (size_t)(argc + 1) * sizeof *argv);
        execv(all[0], all);
        return said(all[0]);
    }
    if (!strcmp(argv[1], "as")) {
        if (setgid(20) || initgroups(name, 20) || setuid(user)) return said(name);
        chdir(getenv("HOME") ?: "/");
        execv(argv[4], argv + 4);
        return said(argv[4]);
    }
    unlink(READY);
    struct session s = {.user = user, .type = 4, .id = -1, .flags = 0x1030};
    if (setaudit_addr(&s, sizeof s) || getaudit_addr(&s, sizeof s)) return said("a session with graphics");
    CALL(RTLD_DEFAULT, void (*)(int, ...), "load_launchd_jobs_at_loginwindow_prompt")(2, NULL);
    /* launchd takes the user from the caller's effective id. 2: nothing starts unasked. */
    seteuid(user);
    pid_t domain = CALL(RTLD_DEFAULT, pid_t (*)(const char *, int, ...), "create_and_switch_to_per_session_launchd")(name, 2, NULL);
    seteuid(0);
    if (domain < 0) return said("launchd");
    int bad = screen(s.id, user, name);
    if (bad) return bad;
    /* launchd ends the session when this process ends or becomes another program. */
    pid_t child = fork();
    if (!child) execv(argv[4], argv + 4), _exit(said(argv[4]));
    fclose(fopen(READY, "w"));
    if (!fork()) {
        char home[256];
        snprintf(home, sizeof home, "/Users/%s", name);
        setenv("HOME", home, 1);
        execl(argv[0], argv[0], "in", argv[2], name, argv[0], "keychain", name, NULL);
        _exit(said(argv[0]));
    }
    int status = 0;
    while (waitpid(child, &status, 0) != child) {}
    return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}
