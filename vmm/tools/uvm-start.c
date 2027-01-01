/*
 * vmm/ci/uvm-start IMAGE VMDIR (built from this file into the folder that holds direct-boot.sh, and uvm-vmm-core or
 * ../hv/build/uvm-vmm-core): direct-boot.sh's start of a prepared VM in one process, without a shell. Prepared means:
 * IMAGE is an HFS+ base whose boot.kc and boot-uuid lie beside it (and, with NETKEY, whose boot-net.kc direct-boot.sh
 * has patched for that key), or VMDIR already holds boot.kc and boot-uuid that are not older than IMAGE. Anything else,
 * and --stop, is handed to direct-boot.sh. With NET=1 the VMM runs through sudo unless this program runs as root (vmnet);
 * NET=user gives the card a network without root: gvproxy, started here, at net.sock in VMDIR (../net/README.md), from
 * UVM_GVPROXY, gvproxy beside this program or ../net/build/gvproxy; UVM_NET_LOCAL=1 opens the Mac and its networks.
 *
 * Environment: direct-boot.sh's (CPUS, MEM, NET, NETKEY, BOOT_ARGS, FRESH_MEMORY, TRIM, VSOCK, DISKDEV, VMM_CORE,
 * FOREGROUND, NETDEV, and the product's kernel setup with the same defaults: UVM_VMM_KEXTS from kexts.txt beside this program or
 * ../kernel/sets/product.txt, UVM_VMM_LINKEDIT, UVM_VMM_LOWMEM, UVM_VMM_SET, UVM_VMM_FAST_IPI, UVM_VMM_READ_NOW,
 * UVM_VMM_PAGES_LATER, UVM_VMM_PAGES_PRIORITY, UVM_VMM_CLOCK_LATER, UVM_VMM_KEEP_KLD, UVM_VMM_FRESH_PANIC, UVM_VMM_WHOLE_NEST,
 * UVM_VMM_READY (off), UVM_VMM_NOT_LOADED, each one empty to turn it off), and
 *   DISKS=PATH[:ro],...   more disks after the base, in order (commas or spaces), read-only where marked
 *   SHARES=TAG=PATH[:ro]  folders of the host, one to a line, seven at most; mount_virtiofs TAG FOLDER mounts one in the guest
 *   PORTS=[IP:]HOSTPORT:GUESTPORT ...   TCP ports to publish on the host (commas or spaces; ../hv/README.md); needs VSOCK
 *   SERIAL=PATH           the serial console's file (default VMDIR/serial.log)
 *   WRITES=PATH           where the guest's changes to IMAGE are kept (uvm-vmm's writes=; default VMDIR/disk.writes, relative to VMDIR)
 *   MORE_BOOT_ARGS=ARGS   added after BOOT_ARGS or the default set
 *   UVM_VMM_SECURE=1      on a base made with mkbase.sh's SECURE=1 (secure-base beside IMAGE or in VMDIR) adds uvm.launchd=1: Apple's
 *                         launchd runs amfid and the services the checks need
 *   UVM_VMM_SECURE=1      the stock kernel's security checks (docs/boot-decisions.md, "Security checks"); NETKEY stays (named exception)
 *   UVM_VMM_CACHE_LATER=1 for a library cache whose signature is in two parts; by itself when image.json beside IMAGE or in VMDIR says so
 *   EVENTS_FD=N           stay the VMM's parent and write one JSON line per event to descriptor N:
 *                         {"event":"started","pid":P,"time":T} and {"event":"exited","code":C,"signal":S,"time":T}
 * A base of macOS 10.x gets the settings that direct-boot.sh gives it, a disk of its own for each start (VMDIR/disk.img), and the
 * agent's sockets in VMDIR/vsock although it has no vsock: a process of this program's serves them (uvm-line.h).
 * Stopping: SIGTERM presses the guest's ACPI power button, which macOS recovery ignores, so a graceful stop goes through
 * the agent's shutdown; SIGQUIT powers the VM off. uvm-start passes SIGTERM, SIGQUIT, SIGINT and SIGHUP on to the VMM.
 * Exit codes with EVENTS_FD: 0 the guest powered off or halted, 2 bad arguments or files, 10 the guest reset,
 * 11 the guest crashed (triple fault), 12 the VMM failed (its own error), 13 the VMM could not be run,
 * 14 power off forced after the processors didn't stop, 15 a port in PORTS can't be had (vmm.err says which), 16 NET=user's
 * gvproxy didn't start (net.log), 128+N killed by signal N.
 */
#include <errno.h>
#include <stdint.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/clonefile.h>
#endif
#include "uvm-line.h"

extern char **environ;

static char here[1024], script[1100];
static int start_dir = -1;
static pid_t child;

static void
fallback(char **argv)
{
	if (start_dir >= 0)
		fchdir(start_dir);
	argv[0] = script;
	execv(script, argv);
	perror(script);
	exit(1);
}

static char *
slurp(const char *path, char *buf, size_t size)
{
	int fd = open(path, O_RDONLY);
	ssize_t n;

	if (fd < 0)
		return (NULL);
	n = read(fd, buf, size - 1);
	close(fd);
	if (n <= 0)
		return (NULL);
	buf[n] = '\0';
	while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r'))
		buf[--n] = '\0';
	return (buf);
}

static int
spit(const char *path, const char *s)
{
	int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);

	if (fd < 0)
		return (-1);
	if (write(fd, s, strlen(s)) != (ssize_t)strlen(s)) {
		close(fd);
		return (-1);
	}
	return (close(fd));
}

static int
newer_or_same(const char *a, const char *b)
{
	struct stat sa, sb;

	if (stat(a, &sa) != 0 || stat(b, &sb) != 0)
		return (0);
	return (sa.st_mtimespec.tv_sec > sb.st_mtimespec.tv_sec ||
	    (sa.st_mtimespec.tv_sec == sb.st_mtimespec.tv_sec && sa.st_mtimespec.tv_nsec >= sb.st_mtimespec.tv_nsec));
}

static int
vm_running(void)
{
	int mib[3] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL};
	static const char *names[] = {"uvm-vmm-core", "qemu-system", "VBoxHeadless", "hvbench", "hvstress"};
	struct kinfo_proc *procs;
	size_t size = 0;

	if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || (procs = malloc(size += 64 * sizeof(*procs))) == NULL)
		return (0);
	if (sysctl(mib, 3, procs, &size, NULL, 0) != 0) {
		free(procs);
		return (0);
	}
	for (size_t i = 0; i < size / sizeof(*procs); i++)
		for (size_t j = 0; j < sizeof(names) / sizeof(names[0]); j++)
			if (strncmp(procs[i].kp_proc.p_comm, names[j], strlen(names[j]) < MAXCOMLEN ? strlen(names[j]) : MAXCOMLEN) == 0) {
				free(procs);
				return (1);
			}
	free(procs);
	return (0);
}

static const char *
env_or(const char *name, const char *dflt)
{
	const char *v = getenv(name);

	return (v != NULL ? v : dflt);
}

static void
pass_on(int sig)
{
	if (child > 0)
		kill(child, sig);
}

static double
now(void)
{
	struct timeval tv;

	gettimeofday(&tv, NULL);
	return (tv.tv_sec + tv.tv_usec / 1e6);
}

#include "net_switch.c"

/* A base of macOS 10.x is attached writable, so each start gets a copy of its own: a clone where the file system can. */
static int
own_disk(const char *from, const char *to)
{
	static char piece[1 << 20];
	ssize_t got = 0;
	int in, out;

	unlink(to);
#ifdef __APPLE__
	if (clonefile(from, to, 0) == 0)
		return (chmod(to, 0600));
#endif
	if ((in = open(from, O_RDONLY)) < 0 || (out = open(to, O_WRONLY | O_CREAT | O_EXCL, 0600)) < 0)
		return (-1);
	while ((got = read(in, piece, sizeof(piece))) > 0)
		if (write(out, piece, (size_t)got) != got)
			return (-1);
	close(in);
	return (got == 0 && close(out) == 0 ? 0 : -1);
}

/* The agent's sockets for a guest without vsock, for as long as the process VMM runs. */
static void
serve_line(pid_t vmm, int efd, int detach)
{
	int fd;

	if (fork() != 0)
		return;
	for (int s = 1; s < 32; s++)
		if (s != SIGKILL && s != SIGSTOP)
			signal(s, SIG_DFL);
	if (efd >= 0)
		close(efd);
	if (detach) {
		setsid();
		if ((fd = open("/dev/null", O_RDWR)) >= 0) {
			dup2(fd, 0);
			dup2(fd, 1);
			dup2(fd, 2);
		}
	}
	_exit(line_serve("vsock", vmm));
}

static int
supervise(pid_t pid, int efd, const char *sysid)
{
	char line[256], buf[32];
	int status, code;

	child = pid;
	signal(SIGTERM, pass_on);
	signal(SIGQUIT, pass_on);
	signal(SIGINT, pass_on);
	signal(SIGHUP, pass_on);
	snprintf(buf, sizeof(buf), "%d\n", (int)pid);
	spit("uvm-vmm.pid", buf);
	snprintf(line, sizeof(line), "{\"event\":\"started\",\"pid\":%d,\"system_id\":\"%s\",\"time\":%.6f}\n", (int)pid, sysid, now());
	(void)write(efd, line, strlen(line));
	while (waitpid(pid, &status, 0) < 0)
		if (errno != EINTR) {
			net_switch_stop();
			return (12);
		}
	net_switch_stop();
	snprintf(line, sizeof(line), "{\"event\":\"exited\",\"code\":%d,\"signal\":%d,\"time\":%.6f}\n",
	    WIFEXITED(status) ? WEXITSTATUS(status) : -1, WIFSIGNALED(status) ? WTERMSIG(status) : 0, now());
	(void)write(efd, line, strlen(line));
	if (WIFSIGNALED(status))
		return (128 + WTERMSIG(status));
	switch ((code = WEXITSTATUS(status))) {
	case 0: return (0);
	case 2: return (10);
	case 3: return (11);
	case 69: return (15);
	case 124: return (14);
	case 127: return (13);
	default: return (code > 128 ? code : 12);
	}
}

int
main(int argc, char **argv)
{
	char image[1024], vmdir[1024], src[1024], path[1200], kc[1200], uuid[256], sysid[64], buf[256];
	char core[1200], cpus[16], disk[1200], vsock[1300], kcarg[2048], kexts[1200], fast[128], preserve[4096] = "--preserve-env=";
	const char *secure = getenv("UVM_VMM_SECURE"), *net = getenv("NET");
	const char *netkey = getenv("NETKEY");
	static char *args[640];
	int n = 0, fd;
	char *p;

	snprintf(here, sizeof(here), "%s", argv[0]);
	if ((p = strrchr(here, '/')) != NULL)
		*p = '\0';
	else
		snprintf(here, sizeof(here), ".");
	snprintf(script, sizeof(script), "%s/direct-boot.sh", here);
	start_dir = open(".", O_RDONLY);
	if (argc != 3 || strcmp(argv[1], "--stop") == 0)
		fallback(argv);
	if (realpath(argv[1], image) == NULL)
		fallback(argv);
	mkdir(argv[2], 0755);
	if (realpath(argv[2], vmdir) == NULL || chdir(vmdir) != 0)
		fallback(argv);
	snprintf(src, sizeof(src), "%s", image);
	*strrchr(src, '/') = '\0';
	snprintf(path, sizeof(path), "%s/secure-base", src);
	int secure_base = secure != NULL && strcmp(secure, "1") == 0 && (access(path, F_OK) == 0 || access("secure-base", F_OK) == 0);
	if (secure != NULL && strcmp(secure, "1") == 0 && !secure_base)
		fprintf(stderr, "UVM_VMM_SECURE=1 on a base made without mkbase.sh's SECURE=1: its library cache keeps hashes for its code only "
		    "and libnetwork stays changed (S7, S9)\n");

	/* macOS 10.x: no vsock and no virtio, none of the changes to the kernel and its start that fit 11 and later, and up to 10.12
	 * a processor that those kernels know (docs/guest-versions.md). */
	char about[4096];
	int older = 0;
	snprintf(path, sizeof(path), "%s/image.json", src);
	if ((slurp(path, about, sizeof(about)) != NULL || slurp("image.json", about, sizeof(about)) != NULL) &&
	    (p = strstr(about, "\"macOS\": \"10.")) != NULL)
		older = atoi(p + 13);
	if (older == 16)
		older = 0;
	if (older != 0)
		netkey = NULL;
	if (older != 0 && older <= 12)
		setenv("UVM_VMM_CPU_MODEL", "306a9", 0);
	if ((p = getenv("UVM_VMM_CPU_MODEL")) != NULL && *p == '\0')
		unsetenv("UVM_VMM_CPU_MODEL");

	snprintf(path, sizeof(path), "%s/boot-uuid", src);
	if (strcmp(src, vmdir) != 0 && slurp(path, uuid, sizeof(uuid)) != NULL && strncmp(uuid, "media=", 6) == 0) {
		snprintf(kc, sizeof(kc), "%s/boot.kc", src);
		if (netkey != NULL && *netkey != '\0') {
			snprintf(path, sizeof(path), "%s/boot-net.key", src);
			snprintf(kc, sizeof(kc), "%s/boot-net.kc", src);
			snprintf(disk, sizeof(disk), "%s/boot.kc", src);
			if (slurp(path, buf, sizeof(buf)) == NULL || strcmp(buf, netkey) != 0 || !newer_or_same(kc, disk))
				fallback(argv);
		}
		ssize_t len = readlink("boot.kc", path, sizeof(path) - 1);
		if (len < 0 || (path[len] = '\0', strcmp(path, kc) != 0)) {
			unlink("boot.kc");
			if (symlink(kc, "boot.kc") != 0)
				fallback(argv);
		}
		strcat(uuid, "\n");
		if (spit("boot-uuid", uuid) != 0)
			fallback(argv);
		uuid[strlen(uuid) - 1] = '\0';
	} else {
		const char *dot = strrchr(image, '.');

		if ((dot != NULL && strcmp(dot, ".dmg") == 0) || slurp("boot-uuid", uuid, sizeof(uuid)) == NULL ||
		    !newer_or_same("boot.kc", image))
			fallback(argv);
	}
	snprintf(disk, sizeof(disk), "%s", image);
	if (older != 0 && strcmp(src, vmdir) != 0) {
		if (own_disk(image, "disk.img") != 0) {
			perror("uvm-start: disk.img");
			return (2);
		}
		snprintf(disk, sizeof(disk), "%s/disk.img", vmdir);
	}

	if (slurp("system-id", sysid, sizeof(sysid)) == NULL || strlen(sysid) != 32) {
		uint8_t b[16];

		arc4random_buf(b, sizeof(b));
		for (int i = 0; i < 16; i++)
			snprintf(sysid + 2 * i, 3, "%02x", b[i]);
		if (spit("system-id", sysid) != 0)
			fallback(argv);
	}
	setenv("UVM_VMM_SYSTEM_ID", sysid, 1);
	setenv("UVM_VMM_SMC", "1", 1);
	setenv("UVM_VMM_FRESH_MEMORY", env_or("FRESH_MEMORY", "1"), 1);
	setenv("UVM_VMM_TRIM", env_or("TRIM", older != 0 ? "0" : "1"), 1);
	setenv("UVM_VMM_DROP_CLASSES", env_or("UVM_VMM_DROP_CLASSES", "IOUSB*,IOHIDInterface,IOBluetooth*,AppleHSBluetooth*,IOThunderbolt*"), 1);
	setenv("UVM_VMM_PAGE_CHUNK", env_or("UVM_VMM_PAGE_CHUNK", older != 0 ? "" : "1"), 1);
	snprintf(kexts, sizeof(kexts), "%s/kexts.txt", here);
	if (access(kexts, R_OK) != 0)
		snprintf(kexts, sizeof(kexts), "%s/../kernel/sets/product.txt", here);
	/* A base whose library cache is signed in two parts (image.json "cache_hashes": "later", hostbase.sh) needs the kernel's check off. */
	const char *later = "0", *jsons[] = {path, "image.json"};
	snprintf(path, sizeof(path), "%s/image.json", src);
	for (int i = 0; i < 2; i++) {
		static char json[16384];
		int fd = open(jsons[i], O_RDONLY);
		ssize_t got = fd < 0 ? 0 : read(fd, json, sizeof(json) - 1);

		if (fd >= 0)
			close(fd);
		json[got > 0 ? got : 0] = '\0';
		if (strstr(json, "\"cache_hashes\": \"later\"") != NULL && strstr(json, "\"macOS\": \"10.") == NULL)
			later = "1";
	}
	setenv("UVM_VMM_CACHE_LATER", env_or("UVM_VMM_CACHE_LATER", later), 1);
	const char *product[][2] = {
		{"UVM_VMM_KEXTS", kexts}, {"UVM_VMM_LINKEDIT", "0"}, {"UVM_VMM_LOWMEM", "512"},
		{"UVM_VMM_SET", "vm_page_bucket_count=131072,preheat_min_bytes=32768:262144"}, {"UVM_VMM_FAST_IPI", "1"},
		{"UVM_VMM_READ_NOW", "128"}, {"UVM_VMM_READY", ""},
		{"UVM_VMM_CLOCK_LATER", "1"}, {"UVM_VMM_KEEP_KLD", "1"}, {"UVM_VMM_FRESH_PANIC", "1"}, {"UVM_VMM_WHOLE_NEST", "1"}, {"UVM_VMM_PAGES_LATER", "5000"}, {"UVM_VMM_PAGES_PRIORITY", "20"},
		{"UVM_VMM_NOT_LOADED", secure != NULL && strcmp(secure, "1") == 0 ? "" : "com.apple.nke.applicationfirewall"},
	};
	for (size_t i = 0; i < sizeof(product) / sizeof(product[0]); i++) {
		const char *v = env_or(product[i][0], older != 0 && strcmp(product[i][0], "UVM_VMM_NOT_LOADED") != 0 ? "" : product[i][1]);

		if (*v == '\0')
			unsetenv(product[i][0]);
		else
			setenv(product[i][0], v, 1);
	}

	if (vm_running()) {
		fprintf(stderr, "another VM is still running, not starting a second one\n");
		return (1);
	}

	snprintf(cpus, sizeof(cpus), "%s", env_or("CPUS", "4"));
	snprintf(core, sizeof(core), "%s", env_or("VMM_CORE", ""));
	if (*core == '\0') {
		snprintf(core, sizeof(core), "%s/uvm-vmm-core", here);
		if (access(core, X_OK) != 0)
			snprintf(core, sizeof(core), "%s/../hv/build/uvm-vmm-core", here);
	}
	int usernet = net != NULL && strcmp(net, "user") == 0;
	if (usernet && net_switch_start(here, vmdir) != 0)
		return (16);
	if (net != NULL && *net != '\0' && !usernet && geteuid() != 0) {
		args[n++] = "sudo";
		for (char **e = environ; *e != NULL; e++)
			if (strncmp(*e, "UVM_", 4) == 0 && (p = strchr(*e, '=')) != NULL &&
			    strlen(preserve) + (size_t)(p - *e) + 2 < sizeof(preserve)) {
				if (preserve[strlen(preserve) - 1] != '=')
					strcat(preserve, ",");
				strncat(preserve, *e, (size_t)(p - *e));
			}
		args[n++] = preserve;
	}
	args[n++] = core;
	args[n++] = "-A"; args[n++] = "-H"; args[n++] = "-u"; args[n++] = "-w"; args[n++] = "-W";
	if (getenv("PAUSE_EXIT") != NULL && *getenv("PAUSE_EXIT") != '\0')
		args[n++] = "-P";
	args[n++] = "-c"; args[n++] = cpus;
	args[n++] = "-m"; args[n++] = (char *)env_or("MEM", "4G");
	args[n++] = "-s"; args[n++] = "0:0,hostbridge";
	static char diskarg[2400], linearg[1300];
	const char *writes = env_or("WRITES", "disk.writes");
	if (*writes == '\0' || strchr(writes, ',') != NULL) {
		fprintf(stderr, "uvm-start: WRITES=%s: a path without commas\n", writes);
		return (2);
	}
	struct stat kept;
	int written = stat(writes, &kept) == 0 && kept.st_size > 0;
	const char *diskdev = env_or("DISKDEV", older != 0 ? "ahci-hd" : "virtio-blk");
	snprintf(diskarg, sizeof(diskarg), "3,%s,%s,writes=%s", diskdev, disk, writes);
	args[n++] = "-s"; args[n++] = diskarg;
	static char netarg[1300];
	if (usernet) {
		snprintf(netarg, sizeof(netarg), "6,virtio-tap,unixgram=%s/net.sock", vmdir);
		args[n++] = "-s"; args[n++] = netarg;
	} else if (net != NULL && *net != '\0') {
		snprintf(netarg, sizeof(netarg), "6,%s", env_or("NETDEV", older != 0 ? "e1000" : "virtio-net"));
		args[n++] = "-s"; args[n++] = netarg;
	}
	static char disks[4096], diskargs[16][1300];
	int slot = 8, d = 0;

	snprintf(disks, sizeof(disks), "%s", env_or("DISKS", ""));
	for (char *tok = strtok(disks, ", "); tok != NULL && d < 16; tok = strtok(NULL, ", ")) {
		char real[1024], *ro = strstr(tok, ":ro");

		if (ro != NULL && ro[3] == '\0')
			*ro = '\0';
		if (start_dir >= 0)
			fchdir(start_dir);
		if (realpath(tok, real) == NULL) {
			fprintf(stderr, "uvm-start: no disk %s\n", tok);
			return (2);
		}
		chdir(vmdir);
		snprintf(diskargs[d], sizeof(diskargs[d]), "%d,%s,%s%s", slot++, older != 0 ? diskdev : "virtio-blk", real, ro != NULL ? ",ro" : "");
		args[n++] = "-s"; args[n++] = diskargs[d++];
	}
	if (older != 0) {
		mkdir("vsock", 0755);
		if (line_make("vsock") != 0) {
			perror("uvm-start: vsock/line.img");
			return (2);
		}
		snprintf(linearg, sizeof(linearg), "5,ahci-hd,%s/vsock/line.img", vmdir);
		args[n++] = "-s"; args[n++] = linearg;
	} else if (strcmp(env_or("VSOCK", "1"), "1") == 0) {
		mkdir("vsock", 0755);
		snprintf(vsock, sizeof(vsock), "7,virtio-sock,guest_cid=3,path=%s/vsock", vmdir);
		args[n++] = "-s"; args[n++] = vsock;
	}
	static char shares[16384], shareargs[7][2200], ports[8192];

	snprintf(shares, sizeof(shares), "%s", env_or("SHARES", ""));
	if (older != 0 && *shares != '\0') {
		fprintf(stderr, "uvm-start: macOS 10.%d has no driver for shared folders\n", older);
		return (2);
	}
	d = 0;
	for (char *tok = strtok(shares, "\n"); tok != NULL; tok = strtok(NULL, "\n"), d++) {
		char real[1024], *folder = strchr(tok, '='), *ro = strrchr(tok, ':');

		if (folder == NULL || d == 7) {
			fprintf(stderr, "uvm-start: %s\n", d == 7 ? "too many shares" : "a share is TAG=PATH or TAG=PATH:ro");
			return (2);
		}
		*folder++ = '\0';
		if (ro != NULL && strcmp(ro, ":ro") == 0)
			*ro = '\0';
		else
			ro = NULL;
		if (start_dir >= 0)
			fchdir(start_dir);
		if (realpath(folder, real) == NULL) {
			fprintf(stderr, "uvm-start: no folder %s\n", folder);
			return (2);
		}
		chdir(vmdir);
		snprintf(shareargs[d], sizeof(shareargs[d]), "%d,virtio-fs,%stag=%s,path=%s", 24 + d, ro != NULL ? "ro," : "", tok, real);
		args[n++] = "-s"; args[n++] = shareargs[d];
	}
	snprintf(ports, sizeof(ports), "%s", env_or("PORTS", ""));
	if (older != 0 && *ports != '\0') {
		fprintf(stderr, "uvm-start: ports can't be published from macOS 10.%d, which has no vsock\n", older);
		return (2);
	}
	for (char *tok = strtok(ports, ", "); tok != NULL; tok = strtok(NULL, ", ")) {
		if (n > 580) {
			fprintf(stderr, "uvm-start: too many ports\n");
			return (2);
		}
		args[n++] = "-p"; args[n++] = tok;
	}
	args[n++] = "-s"; args[n++] = "31,lpc"; args[n++] = "-l"; args[n++] = "com1,stdio";
	snprintf(fast, sizeof(fast), "serial=0 delay_above_gb=1 nbuf=1024 lq_nslots=2%s%s", getenv("UVM_VMM_LOWMEM") == NULL ? " max_valid_dma_addr=512" : "",
	    getenv("UVM_VMM_LINKEDIT") == NULL ? " keepsyms=1" : "");
	const char *bootargs = getenv("BOOT_ARGS"), *more = getenv("MORE_BOOT_ARGS");
	if (bootargs == NULL)
		bootargs = older != 0 ? "serial=0 keepsyms=1" : atoi(cpus) <= 1 ? "serial=0" : fast;
	snprintf(kcarg, sizeof(kcarg), "kcboot,%s/boot.kc,%s,%s%s%s%s%s%s", vmdir, uuid, bootargs,
	    more != NULL && *more != '\0' ? " " : "", more != NULL ? more : "", secure_base ? " uvm.launchd=1" : "", older != 0 ? " uvm.line=disk" : "",
	    written ? " uvm.check=1" : "");
	args[n++] = "-f"; args[n++] = kcarg;
	args[n] = NULL;

	const char *events = getenv("EVENTS_FD");
	int efd = events != NULL ? atoi(events) : -1;

	if (usernet && net_switch_ready() != 0) {
		net_switch_stop();
		return (16);
	}

	if (events != NULL || getenv("FOREGROUND") == NULL) {
		pid_t pid = fork();

		if (pid < 0)
			fallback(argv);
		if (pid > 0 && older != 0)
			serve_line(pid, efd, events == NULL);
		if (pid > 0 && events != NULL)
			return (supervise(pid, efd, sysid));
		if (pid > 0) {
			snprintf(buf, sizeof(buf), "%d\n", (int)pid);
			spit("uvm-vmm.pid", buf);
			printf("uvm-vmm %d: %s, system-id %s, serial in %s/serial.log\n", (int)pid, strrchr(image, '/') + 1, sysid, vmdir);
			return (0);
		}
		if (events == NULL) {
			setsid();
			signal(SIGHUP, SIG_IGN);
		}
		if ((fd = open("/dev/null", O_RDONLY)) >= 0)
			dup2(fd, 0);
		if ((fd = open(env_or("SERIAL", "serial.log"), O_WRONLY | O_CREAT | O_TRUNC, 0644)) >= 0)
			dup2(fd, 1);
		if ((fd = open("vmm.err", O_WRONLY | O_CREAT | O_TRUNC, 0644)) >= 0)
			dup2(fd, 2);
	} else if (older != 0) {
		serve_line(getpid(), -1, 1);
	}
	if (strcmp(args[0], "sudo") == 0)
		execvp("sudo", args);
	else
		execv(args[0], args);
	perror(args[0]);
	_exit(127);
}
